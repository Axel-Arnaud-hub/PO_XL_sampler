import BackgroundTasks
import Foundation
import UIKit

/// Drapeau d'annulation partagé entre l'interface et le fil de rendu.
final class RenderCancel {
    private let lock = NSLock()
    private var flag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
}

/// Garde un rendu en vie quand on quitte l'appli : tâche de fond iOS 26 (« continued processing »,
/// avec la progression affichée par le système) si elle est disponible, sinon le délai de fond classique.
/// Le moteur audio tourne aussi en arrière-plan (mode audio), ce qui garde l'appli active.
final class BackgroundRender {
    private let lock = NSLock()
    private var bgID: UIBackgroundTaskIdentifier = .invalid
    private var task: AnyObject?
    private var finished = false
    private var lastUnits: Int64 = -1

    /// À appeler sur le fil principal.
    func start(title: String, cancel: RenderCancel) {
        bgID = UIApplication.shared.beginBackgroundTask(withName: "render") { [weak self] in self?.endBackgroundTime() }
        if #available(iOS 26.0, *) {
            let id = (Bundle.main.bundleIdentifier ?? "sampler") + ".render." + String(UUID().uuidString.prefix(8))
            let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
                guard let task = t as? BGContinuedProcessingTask else {
                    t.setTaskCompleted(success: false)
                    return
                }
                task.progress.totalUnitCount = 100
                task.expirationHandler = { cancel.cancel() }
                self?.attach(task)
            }
            guard ok else { return }
            let request = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: "rendering")
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                Log.write("Tâche de fond refusée : \(error.localizedDescription)")
            }
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        lock.lock()
        let done = finished
        if !done { self.task = task }
        lock.unlock()
        if done { task.setTaskCompleted(success: true) }
    }

    /// Progression 0..1 (n'importe quel fil).
    func progress(_ p: Double) {
        guard #available(iOS 26.0, *) else { return }
        lock.lock()
        let task = self.task as? BGContinuedProcessingTask
        let units = Int64(max(0, min(1, p)) * 100)
        let changed = units != lastUnits
        lastUnits = units
        lock.unlock()
        if changed, let task { task.progress.completedUnitCount = units }
    }

    /// Fin du rendu (n'importe quel fil).
    func finish(success: Bool) {
        lock.lock()
        finished = true
        let t = task
        task = nil
        lock.unlock()
        if #available(iOS 26.0, *), let task = t as? BGContinuedProcessingTask {
            task.progress.completedUnitCount = 100
            task.setTaskCompleted(success: success)
        }
        DispatchQueue.main.async { self.endBackgroundTime() }
    }

    private func endBackgroundTime() {
        if bgID != .invalid {
            UIApplication.shared.endBackgroundTask(bgID)
            bgID = .invalid
        }
    }
}
