import Foundation
import CommonCrypto
import CryptoKit

/// 小端三十二位字数组；模乘采用加倍约减，不依赖机器字宽之外的整数类型。
public struct BigUInt: Equatable, Comparable, Sendable {
    private var words: [UInt32]
    public init(_ value: UInt64 = 0) {
        words = [UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)]
        normalize()
    }
    public init?(hex: String) {
        guard !hex.isEmpty, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        words = []
        var end = hex.endIndex
        while end > hex.startIndex {
            let start = hex.index(end, offsetBy: -8, limitedBy: hex.startIndex) ?? hex.startIndex
            guard let word = UInt32(hex[start..<end], radix: 16) else { return nil }
            words.append(word); end = start
        }
        normalize()
    }
    public init(bigEndian bytes: [UInt8]) {
        self.init()
        for byte in bytes { for _ in 0..<8 { self = self + self }; self = self + BigUInt(UInt64(byte)) }
    }
    public var hex: String {
        guard let last = words.last else { return "0" }
        return String(last, radix: 16) + words.dropLast().reversed().map { String(format: "%08x", $0) }.joined()
    }
    public static func < (lhs: BigUInt, rhs: BigUInt) -> Bool {
        if lhs.words.count != rhs.words.count { return lhs.words.count < rhs.words.count }
        for (a, b) in zip(lhs.words.reversed(), rhs.words.reversed()) where a != b { return a < b }
        return false
    }
    public static func + (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        var result = BigUInt(); var carry: UInt64 = 0
        for i in 0..<max(lhs.words.count, rhs.words.count) {
            let sum = UInt64(i < lhs.words.count ? lhs.words[i] : 0) + UInt64(i < rhs.words.count ? rhs.words[i] : 0) + carry
            result.words.append(UInt32(truncatingIfNeeded: sum)); carry = sum >> 32
        }
        if carry != 0 { result.words.append(UInt32(carry)) }
        return result
    }
    public static func - (lhs: BigUInt, rhs: BigUInt) -> BigUInt {
        precondition(lhs >= rhs)
        var result = lhs; var borrow: UInt64 = 0
        for i in lhs.words.indices {
            let sub = UInt64(i < rhs.words.count ? rhs.words[i] : 0) + borrow
            let value = UInt64(lhs.words[i])
            result.words[i] = UInt32(truncatingIfNeeded: value &- sub); borrow = value < sub ? 1 : 0
        }
        result.normalize(); return result
    }
    public func modulo(_ modulus: BigUInt) -> BigUInt {
        precondition(modulus != BigUInt())
        var result = BigUInt()
        for i in (0..<bitCount).reversed() {
            result = result + result
            if bit(i) { result = result + BigUInt(1) }
            if result >= modulus { result = result - modulus }
        }
        return result
    }
    public func modPow(_ exponent: BigUInt, modulus: BigUInt) -> BigUInt {
        precondition(modulus != BigUInt())
        var result = BigUInt(1).modulo(modulus)
        var base = modulo(modulus)
        for i in 0..<exponent.bitCount {
            if exponent.bit(i) { result = result.multiplyMod(base, modulus) }
            if i + 1 < exponent.bitCount { base = base.multiplyMod(base, modulus) }
        }
        return result
    }
    private func multiplyMod(_ other: BigUInt, _ modulus: BigUInt) -> BigUInt {
        var result = BigUInt(); var value = self
        for i in 0..<other.bitCount {
            if other.bit(i) { result = result + value; if result >= modulus { result = result - modulus } }
            value = value + value; if value >= modulus { value = value - modulus }
        }
        return result
    }
    private var bitCount: Int { words.isEmpty ? 0 : (words.count - 1) * 32 + 32 - words.last!.leadingZeroBitCount }
    private func bit(_ index: Int) -> Bool { words[index / 32] & (1 << (index % 32)) != 0 }
    private mutating func normalize() { while words.last == 0 { words.removeLast() } }
}

public enum NeteaseCrypto {
    public enum CryptoError: Error { case invalidSecretKey, aesFailure(Int32) }
    public static let rsaModulusHex = "00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7"
    public static func encryptWeApi(jsonPayload: String) throws -> [String: String] {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8)
        var random = SystemRandomNumberGenerator()
        let secret = String(bytes: (0..<16).map { _ in alphabet[Int(UInt8.random(in: .min ... .max, using: &random)) % 62] }, encoding: .utf8)!
        return try encryptWeApi(jsonPayload: jsonPayload, secretKey: secret)
    }
    /// 固定密钥入口用于独立向量复现；实际网络请求使用随机密钥入口。
    public static func encryptWeApi(jsonPayload: String, secretKey: String) throws -> [String: String] {
        guard secretKey.utf8.count == 16, secretKey.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { throw CryptoError.invalidSecretKey }
        let first = try aes(Data(jsonPayload.utf8), key: "0CoJUm6Qyw8W8jud", cbc: true).base64EncodedString()
        let params = try aes(Data(first.utf8), key: secretKey, cbc: true).base64EncodedString()
        let key = BigUInt(bigEndian: Array(secretKey.utf8.reversed())).modPow(BigUInt(65537), modulus: BigUInt(hex: rsaModulusHex)!).hex
        return ["params": params, "encSecKey": String(repeating: "0", count: max(0, 256 - key.count)) + key]
    }
    public static func encryptEApi(apiPath: String, jsonPayload: String) throws -> [String: String] {
        let message = "nobody\(apiPath)use\(jsonPayload)md5forencrypt"
        let digest = Insecure.MD5.hash(data: Data(message.utf8)).map { String(format: "%02x", $0) }.joined()
        let data = Data("\(apiPath)-36cd479b6b5-\(jsonPayload)-36cd479b6b5-\(digest)".utf8)
        return ["params": try aes(data, key: "e82ckenh8dichen8", cbc: false).map { String(format: "%02X", $0) }.joined()]
    }
    private static func aes(_ input: Data, key: String, cbc: Bool) throws -> Data {
        let keyBytes = Array(key.utf8); let iv = Array("0102030405060708".utf8)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var written = 0
        let status = keyBytes.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                input.withUnsafeBytes { dataPtr in
                    output.withUnsafeMutableBytes { outputPtr in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding | (cbc ? 0 : kCCOptionECBMode)),
                            keyPtr.baseAddress, keyBytes.count, cbc ? ivPtr.baseAddress : nil, dataPtr.baseAddress, input.count,
                            outputPtr.baseAddress, outputPtr.count, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw CryptoError.aesFailure(status) }
        return Data(output.prefix(written))
    }
}
