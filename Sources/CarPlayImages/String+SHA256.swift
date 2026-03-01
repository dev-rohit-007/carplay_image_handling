import Foundation
import CryptoKit

extension String {
    var cpImage_sha256: String {
        guard let data = data(using: .utf8) else { return self }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
