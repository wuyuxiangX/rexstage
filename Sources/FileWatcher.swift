import Darwin
import Foundation

/// Atomic-rename-safe local file watcher.
/// Watches both the target file FD (in-place writes) and its parent directory FD (atomic tmp+rename),
/// debouncing bursts and comparing (inode, size, mtime) before notifying on the main queue.
final class FileWatcher {
  struct FileSig: Equatable {
    let inode: UInt64
    let size: Int64
    let mtimeSec: Int
    let mtimeNsec: Int
  }

  private static let queue = DispatchQueue(label: "rexstage.filewatcher", qos: .utility)

  let url: URL
  private let onChange: () -> Void
  private let stateLock = NSLock()
  private var dirSource: DispatchSourceFileSystemObject?
  private var fileSource: DispatchSourceFileSystemObject?
  private var lastSig: FileSig?
  private var pendingWork: DispatchWorkItem?
  private var stopped = false

  init(url: URL, onChange: @escaping () -> Void) {
    self.url = url.standardizedFileURL
    self.onChange = onChange
    self.lastSig = Self.statSig(self.url.path)
    Self.queue.async { [weak self] in
      self?.startSources()
    }
  }

  deinit {
    stop()
  }

  /// Synchronously cancels all kqueue sources and pending timers so FDs never leak even if `self` is released immediately.
  func stop() {
    stateLock.lock()
    if stopped { stateLock.unlock(); return }
    stopped = true
    let work = pendingWork; pendingWork = nil
    let fs = fileSource; fileSource = nil
    let ds = dirSource; dirSource = nil
    stateLock.unlock()

    work?.cancel()
    fs?.cancel()
    ds?.cancel()
  }

  private var isStopped: Bool {
    stateLock.lock(); defer { stateLock.unlock() }
    return stopped
  }

  private func startSources() {
    guard !isStopped else { return }
    let parentPath = url.deletingLastPathComponent().path
    let dfd = open(parentPath, O_EVTONLY)
    if dfd >= 0 {
      let ds = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: dfd,
        eventMask: [.write, .rename, .attrib],
        queue: Self.queue
      )
      ds.setEventHandler { [weak self] in self?.scheduleCheck() }
      ds.setCancelHandler { close(dfd) }

      stateLock.lock()
      if stopped {
        stateLock.unlock()
        ds.resume()
        ds.cancel()
        return
      }
      dirSource = ds
      stateLock.unlock()
      ds.resume()
    }
    attachFileSource()
  }

  private func attachFileSource() {
    stateLock.lock()
    let old = fileSource
    fileSource = nil
    let alreadyStopped = stopped
    stateLock.unlock()
    old?.cancel()
    guard !alreadyStopped else { return }

    let ffd = open(url.path, O_EVTONLY)
    guard ffd >= 0 else { return }
    let fs = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: ffd,
      eventMask: [.write, .extend, .attrib, .rename, .delete],
      queue: Self.queue
    )
    fs.setEventHandler { [weak self, weak fs] in
      guard let self else { return }
      if let fs, !fs.data.intersection([.delete, .rename]).isEmpty {
        self.detachFileSourceIfCurrent(fs)
      }
      self.scheduleCheck()
    }
    fs.setCancelHandler { close(ffd) }

    stateLock.lock()
    if stopped {
      stateLock.unlock()
      fs.resume()
      fs.cancel()
      return
    }
    fileSource = fs
    stateLock.unlock()
    fs.resume()
  }

  private func detachFileSourceIfCurrent(_ fs: DispatchSourceFileSystemObject) {
    stateLock.lock()
    guard fileSource === fs else { stateLock.unlock(); return }
    fileSource = nil
    stateLock.unlock()
    fs.cancel()
  }

  private func scheduleCheck() {
    stateLock.lock()
    guard !stopped else { stateLock.unlock(); return }
    let old = pendingWork
    let work = DispatchWorkItem { [weak self] in self?.checkNow() }
    pendingWork = work
    stateLock.unlock()

    old?.cancel()
    Self.queue.asyncAfter(deadline: .now() + 0.14, execute: work)
  }

  private func checkNow() {
    guard !isStopped else { return }
    guard let sig = Self.statSig(url.path) else { return }
    let prev = lastSig
    if sig == prev { return }
    let inodeChanged = (prev != nil && prev?.inode != sig.inode)
    lastSig = sig

    stateLock.lock()
    let needsAttach = inodeChanged || fileSource == nil
    stateLock.unlock()
    if needsAttach {
      attachFileSource()
    }
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.isStopped else { return }
      self.onChange()
    }
  }

  private static func statSig(_ path: String) -> FileSig? {
    var st = stat()
    guard stat(path, &st) == 0 else { return nil }
    return FileSig(
      inode: UInt64(st.st_ino),
      size: Int64(st.st_size),
      mtimeSec: st.st_mtimespec.tv_sec,
      mtimeNsec: st.st_mtimespec.tv_nsec
    )
  }
}
