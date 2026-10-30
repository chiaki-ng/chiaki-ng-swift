import Foundation
import Testing
import ChiakiModels
@testable import ChiakiDiagnostics

private let redactor = LogRedactor(salt: Data(repeating: 7, count: 16))

@Test func redactorPatternsAllCompile() {
    #expect(LogRedactor.patternsCompiled)
}

@Test func redactorReplacesNetworkIdentifiersConsistently() {
    let line = "Local play: \"Living room PS5\" MAC 0011223344ff at 192.168.20.111:9295, discovery; "
        + "public 203.0.113.9 link fe80::1c2b:3d4e:5f60:7a8b"
    let redacted = redactor.redact(line)
    #expect(!redacted.contains("Living room"))
    #expect(!redacted.contains("0011223344ff"))
    #expect(!redacted.contains("192.168.20.111"))
    #expect(!redacted.contains("203.0.113.9"))
    #expect(!redacted.contains("fe80::1c2b"))
    #expect(redacted.contains("\"[console#"))
    #expect(redacted.contains("[hex#"))
    #expect(redacted.contains("[lan-ip#"))
    #expect(redacted.contains("]:9295"))
    #expect(redacted.contains("[ip#"))
    #expect(redacted.contains("[ip6#"))
    #expect(redactor.redact("192.168.20.111") == redactor.redact("192.168.20.111"))
    #expect(redactor.redact("192.168.20.111") != redactor.redact("192.168.20.112"))
    #expect(LogRedactor(salt: Data(repeating: 9, count: 16)).redact("10.0.0.2") != redactor
        .redact("10.0.0.2"))
    #expect(redactor.redact(redacted) == redacted)
}

@Test func redactorKeepsTimestampsLoopbackAndShortValues() {
    let line = "1970-01-01T00:00:00.000Z [INFO] [Example.swift:42 connect()] bound 127.0.0.1:9295 and 0.0.0.0, "
        + "stage=2 elapsed=1200 ms, id abcdef12…, seq 00:00:01"
    #expect(redactor.redact(line) == line)
    let mac = "aa:bb:cc:dd:ee:ff"
    #expect(redactor.redact("pad \(mac)").hasPrefix("pad [mac#"))
}

@Test func redactorStripsSecretsTokensAndHomeFolders() {
    let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    let line = "Authorization: Bearer \(jwt) npsso=abcDEF123 \"refresh_token\": \"zzz\" {\"name\": \"ok\"} "
        + "folder /Users/player/Library/Logs/chiaki-ng account 1234567890123456789 "
        + "session 9b2c4d6e-1f3a-4b5c-8d7e-0f1a2b3c4d5e blob "
        + "QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5YWJjZGVm"
    let redacted = redactor.redact(line)
    #expect(redacted.contains("Bearer [redacted]"))
    #expect(!redacted.contains("eyJ"))
    #expect(redactor.redact("got \(jwt) back") == "got [token] back")
    #expect(redacted.contains("npsso=[redacted]"))
    #expect(redacted.contains("\"refresh_token\": \"[redacted]\""))
    #expect(redacted.contains("{\"name\": \"ok\"}"))
    #expect(redacted.contains("folder /Users/[user]/Library/Logs/chiaki-ng"))
    #expect(redacted.contains("account [id#"))
    #expect(redacted.contains("session [uuid#"))
    #expect(redacted.contains("blob [blob#"))
    #expect(!redacted.contains("QUJDREVG"))
    #expect(redactor.redact("https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize?code=abc&x=1")
        .contains("code=[redacted]&x=1"))
    let path = "/Applications/chiaki-ng.app/Contents/Frameworks/libchiaki-native-core-component.dylib"
    #expect(redactor.redact(path) == path)
}

@Test func redactorTagsAreTheFirstFourSaltedHashBytesInLowercaseHex() {
    #expect(redactor.tag("ip", "192.168.20.111") == "[ip#a5faf4ce]")
}

@Test func redactorTagsTheAddressesInSessionDescriptionsAndKeepsPortsAndCandidateTypes() {
    let sdp = #"{"sdp": "v=0\r\no=- 4611 2 IN IP4 127.0.0.1\r\nc=IN IP4 203.0.113.9\r\n"#
        + #"a=candidate:1 1 udp 2122260223 192.168.1.5 54321 typ host\r\n"#
        + #"a=candidate:2 1 UDP 1686052607 198.51.100.7 61000 typ srflx raddr 192.168.1.5 rport 54321\r\n"#
        + #"a=candidate:3 1 udp 41885439 2001:db8:5::17 3478 typ relay raddr 2001:db8:9:1::2 rport 61001\r\n"#
        + #"c=IN IP6 2001:DB8::AB\r\na=fingerprint:sha-256 AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:"#
        + #"AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89\r\na=mid:0\r\na=sctp-port:5000\r\n"}"#
    let redacted = redactor.redact(sdp)
    for address in [
        "203.0.113.9",
        "192.168.1.5",
        "198.51.100.7",
        "2001:db8:5::17",
        "2001:db8:9:1::2",
        "DB8::AB"
    ] {
        #expect(!redacted.contains(address))
    }
    #expect(redacted.contains("c=IN IP4 [ip#"))
    #expect(redacted.contains("c=IN IP6 [ip6#"))
    #expect(redacted.contains("] 54321 typ host"))
    #expect(redacted.contains("] 61000 typ srflx raddr [lan-ip#"))
    #expect(redacted.contains("] rport 54321"))
    #expect(redacted.contains("] 3478 typ relay raddr [ip6#"))
    #expect(redacted.contains("] rport 61001"))
    #expect(redacted.contains("IN IP4 127.0.0.1"))
    #expect(redacted.contains("a=fingerprint:sha-256 AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD"))
    #expect(redacted.contains("a=mid:0\\r\\na=sctp-port:5000"))
    #expect(redactor.redact(redacted) == redacted)
}

@Test func redactorTagsBracketedMappedAndSentenceEndAddresses() {
    let mapped = redactor.redact("peer ::ffff:203.0.113.9 and ::FFFF:192.168.1.5")
    #expect(mapped == "peer \(redactor.redact("203.0.113.9")) and \(redactor.redact("192.168.1.5"))")
    #expect(redactor.redact("nat64 64:ff9b::198.51.100.7").hasPrefix("nat64 [ip6#"))
    #expect(!redactor.redact("nat64 64:ff9b::198.51.100.7").contains("198.51"))
    #expect(redactor.redact("::ffff:127.0.0.1") == "::ffff:127.0.0.1")
    let bracketed = redactor.redact("selected [2001:db8::1]:5000 <-> 198.51.100.7:61000")
    #expect(bracketed.hasPrefix("selected [[ip6#"))
    #expect(bracketed.contains("]]:5000 <-> [ip#"))
    #expect(bracketed.hasSuffix("]:61000"))
    #expect(!redactor.redact("connected to 203.0.113.9.").contains("203.0.113.9"))
    #expect(redactor.redact("connected to 203.0.113.9.").hasSuffix("]."))
    #expect(!redactor.redact("via fe80::1c2b:3d4e:5f60:7a8b.").contains("fe80"))
    #expect(!redactor.redact("turn:203.0.113.9:3478?transport=udp").contains("203.0.113.9"))
    #expect(!redactor.redact("zone fe80::1%en0").contains("fe80::1"))
}

@Test func redactorLeavesVersionsTimesAndHexIdsThatAreNotAddresses() {
    let line = "2026-10-30T04:50:11.120047+00:00 version 1.2.3 build v10.2.3-rc1 partyVersion 4.0.1 "
        + "at 12:34:56 or 12:34:56.789, 23:59:59. release 13.60.0 seq 00:00:01 "
        + "frame 0x0070 ack 0x2470 type 0070 counter 4c47 offset 280 length 288 prefix 01 00 1c 01 81 1c "
        + "std::move Foo::bar a=mid:0 a=msid:0 0 ratio 1.5.2 rtt 0.25 ms"
    #expect(redactor.redact(line) == line)
    #expect(redactor.redact("v 1.2.3.4.5") == "v 1.2.3.4.5")
}

@Test func redactorMasksAPartyVoiceLogLine() {
    let party = "[PARTY] direct link to member ...05737 connected via 198.51.100.7:61000"
    let http = #"[HTTP] party.bridge.answer client_error HTTP 400 attempts=1 120ms "#
        + #"body="{\"sdp\":\"c=IN IP4 203.0.113.9\\r\\na=candidate:1 1 udp 2122260223 10.0.0.8 50000 typ host\"}""#
    let redactedParty = redactor.redact(party)
    let redactedHTTP = redactor.redact(http)
    #expect(redactedParty.hasPrefix("[PARTY] direct link to member ...05737 connected via [ip#"))
    #expect(redactedParty.hasSuffix("]:61000"))
    #expect(!redactedHTTP.contains("203.0.113.9"))
    #expect(!redactedHTTP.contains("10.0.0.8"))
    #expect(redactedHTTP.contains("] 50000 typ host"))
}
