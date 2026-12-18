import Foundation
import Darwin

/// 只使用本进程内数据和 Unix socketpair，不连接中继。
@main
struct RelayGuardTests {
    static func main() throws {
        let valid = ["protocol": "nps/2"]
        for invalid: [String: Any] in [[:], ["protocol": "nps/1"], ["protocol": 2], ["protocol": NSNull()]] {
            var gate = RelayHandshakeGate()
            do {
                try gate.check("challenge", invalid)
                fatalError("accepted incompatible challenge")
            } catch RelayClientError.incompatible {}
            try gate.check("challenge", valid)
            do {
                try gate.check("welcome", invalid)
                fatalError("accepted incompatible welcome")
            } catch RelayClientError.incompatible {}
        }
        var gate = RelayHandshakeGate()
        do {
            try gate.check("welcome", valid)
            fatalError("accepted unsolicited welcome")
        } catch RelayClientError.denied {}
        try gate.check("challenge", valid)
        try gate.check("welcome", valid)
        do {
            try gate.check("welcome", valid)
            fatalError("accepted duplicate welcome")
        } catch RelayClientError.denied {}
        do {
            try gate.check("denied", [:])
            fatalError("ignored denial")
        } catch RelayClientError.denied {}
        print("PASS: version and handshake rejection")

        let budget = RelayReceiveBudget(bytes: RelayInbox.maximum + 1)
        let other = RelayInbox(budget: budget)
        do {
            let inbox = RelayInbox(budget: budget)
            precondition(inbox.append(Data(count: RelayInbox.maximum)))
            precondition(!inbox.append(Data([1])))
            precondition(inbox.take(1) == nil)
            precondition(inbox.append(Data(count: RelayInbox.maximum)))
            precondition(!other.append(Data([1, 2])))
            precondition(inbox.take(1)?.count == 1)
            precondition(other.append(Data([1, 2])))
            precondition(other.take(1) == Data([1]))
        }
        precondition(other.take(1) == Data([2]))
        precondition(other.append(Data(count: RelayInbox.maximum)))
        print("PASS: stream overflow, shared receive budget, read and deallocation")

        var sockets: [Int32] = [-1, -1]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
        let local = TCPConnection(fd: sockets[0])
        var timeout = timeval(tv_sec: 0, tv_usec: 50000)
        precondition(setsockopt(sockets[0], SOL_SOCKET, SO_RCVTIMEO, &timeout,
                                socklen_t(MemoryLayout<timeval>.size)) == 0)
        precondition(local.read() == nil && local.readTimedOut)
        Darwin.close(sockets[1])
        precondition(local.read() == nil && !local.readTimedOut)
        precondition(RelayTermination(closePayload: Data([15, 163])) == .revoked)
        precondition(RelayTermination(closePayload: Data([15, 160])) == .idle)
        precondition(RelayTermination(closePayload: Data()) == .disconnected)
        precondition(RelayTermination.readTimeout.message != RelayTermination.disconnected.message)
        print("PASS: timeout, EOF, revoke, idle and disconnect reasons")
    }
}
