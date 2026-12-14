// 차단 목록 manifest 서명 도구 (Ed25519, CryptoKit). 앱은 공개 키로 manifest.json.sig를 확인한다(RuleUpdater).
//
//   swift tools/blocklists/sign.swift keygen            서명 키 만들기(이미 있으면 공개 키만 보여 줌)
//   swift tools/blocklists/sign.swift sign <manifest>   <manifest>.sig 만들기
//
// 개인 키: ~/.config/tiptoe/rules-signing.key (저장소 밖, 권한 600). 잃어버리면 새 키로 바꾼 앱 업데이트가 필요하다.
// 비밀번호 관리자 등에 따로 백업해 둔다. 공개 키는 RuleUpdater.signingPublicKey에 넣는다.
import CryptoKit
import Foundation

let keyURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/tiptoe/rules-signing.key")

func loadKey() throws -> Curve25519.Signing.PrivateKey {
    let text = try String(contentsOf: keyURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw = Data(base64Encoded: text) else { throw NSError(domain: "sign", code: 1) }
    return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
}

let args = CommandLine.arguments
switch args.dropFirst().first {
case "keygen":
    if let existing = try? loadKey() {
        print("이미 있음. 공개 키:", existing.publicKey.rawRepresentation.base64EncodedString())
        exit(0)
    }
    let key = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print("만듦:", keyURL.path)
    print("공개 키:", key.publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard args.count >= 3 else { print("사용: sign <manifest.json>"); exit(2) }
    let manifest = URL(fileURLWithPath: args[2])
    let data = try Data(contentsOf: manifest)
    let signature = try loadKey().signature(for: data)
    try signature.base64EncodedString().write(to: manifest.appendingPathExtension("sig"), atomically: true, encoding: .utf8)
    print("서명:", manifest.appendingPathExtension("sig").path)
default:
    print("사용: keygen | sign <manifest.json>")
    exit(2)
}
