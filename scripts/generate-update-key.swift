// Creates a new update signing key pair.
// Usage: swift scripts/generate-update-key.swift
import CryptoKit
import Foundation

let key = Curve25519.Signing.PrivateKey()
print("Public key  (put in release.config → UPDATE_PUBLIC_KEY):")
print(key.publicKey.rawRepresentation.base64EncodedString())
print("")
print("Private key (GitHub repo → Settings → Secrets and variables → Actions → UPDATE_PRIVATE_KEY):")
print(key.rawRepresentation.base64EncodedString())
