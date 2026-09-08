import Foundation
import Darwin

// Swap complete bundles instead of overwriting the signed executable of a running app.
let arguments = CommandLine.arguments
guard arguments.count == 3 else { exit(2) }
let staged = arguments[1]
let destination = arguments[2]
do {
    if FileManager.default.fileExists(atPath: destination) {
        guard renamex_np(staged, destination, UInt32(RENAME_SWAP)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    } else {
        try FileManager.default.moveItem(atPath: staged, toPath: destination)
    }
} catch {
    fputs("Не удалось обновить приложение: \(error.localizedDescription)\n", stderr)
    exit(1)
}
