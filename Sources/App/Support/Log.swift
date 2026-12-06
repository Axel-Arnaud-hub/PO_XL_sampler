import Foundation

/// Journal écrit dans Documents/journal.txt, lisible depuis l'app Fichiers.
/// Sans débogueur, c'est le seul moyen de voir ce qui s'est passé sur l'iPhone.
enum Log {
    private static let queue = DispatchQueue(label: "sampler.log")

    static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("journal.txt")
    }

    static func write(_ message: String) {
        let line = "\(Date()) \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
