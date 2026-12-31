// Threads for work that has to wait: for a file, or for the recognizer. Swift's own threads are one per core and shared
// by the whole app. When all of them wait, nothing can go on, not even what they wait for.
import Foundation

final class WaitingRoom: TaskExecutor {
    /// Files go one after the other, so a hundred of them take one thread.
    static let files = WaitingRoom(DispatchQueue(label: "Talkspun.files", qos: .userInitiated))
    /// Dictations never wait for a thread.
    static let dictation = WaitingRoom(DispatchQueue(label: "Talkspun.dictation", qos: .userInitiated, attributes: .concurrent))

    private let queue: DispatchQueue

    private init(_ queue: DispatchQueue) { self.queue = queue }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        self.queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
