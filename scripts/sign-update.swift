// Signs a release zip with the Ed25519 update key.
// Usage: UPDATE_PRIVATE_KEY=<base64> swift scripts/sign-update.swift build/VoxelPulse.zip > build/VoxelPulse.zip.sig
import CryptoKit
import Foundation

let env = ProcessInfo.processInfo.environment
guard CommandLine.arguments.count == 2,
      let raw = env["UPDATE_PRIVATE_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
      let keyData = Data(base64Encoded: raw) else {
    FileHandle.standardError.write("usage: UPDATE_PRIVATE_KEY=<base64> swift sign-update.swift <file>\n".data(using: .utf8)!)
    exit(1)
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: keyData)
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
print(try key.signature(for: data).base64EncodedString())
