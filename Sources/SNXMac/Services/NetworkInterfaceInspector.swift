import Foundation
import Darwin

struct TunnelInterfaceInfo: Equatable, Sendable {
    let name: String
    let ipAddress: String
    let isUpAndRunning: Bool
}

protocol NetworkInterfaceInspecting: Sendable {
    func activeUtunInterfaces() -> [TunnelInterfaceInfo]
    func inspectInterface(named interfaceName: String?, expectedIP: String?) -> TunnelInterfaceInfo?
}

final class NetworkInterfaceInspector: NetworkInterfaceInspecting, @unchecked Sendable {
    func activeUtunInterfaces() -> [TunnelInterfaceInfo] {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return []
        }
        defer { freeifaddrs(ifaddrPointer) }

        var results: [TunnelInterfaceInfo] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = firstAddr

        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }

            guard let addr = current.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }

            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("utun") else { continue }

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let addrLen = socklen_t(addr.pointee.sa_len)
            let result = getnameinfo(
                addr,
                addrLen,
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )

            if result == 0 {
                let ip = String(cString: hostBuffer)
                // Ignora link-local IPv6 fe80:: quando houver outros endereços
                if family == AF_INET6 && ip.hasPrefix("fe80:") {
                    continue
                }
                results.append(TunnelInterfaceInfo(name: name, ipAddress: ip, isUpAndRunning: isUp))
            }
        }

        return results
    }

    func inspectInterface(named interfaceName: String?, expectedIP: String?) -> TunnelInterfaceInfo? {
        let interfaces = activeUtunInterfaces().filter { $0.isUpAndRunning }

        if let interfaceName, !interfaceName.isEmpty {
            if let exact = interfaces.first(where: { $0.name == interfaceName }) {
                return exact
            }
        }

        if let expectedIP, !expectedIP.isEmpty {
            if let byIP = interfaces.first(where: { $0.ipAddress == expectedIP }) {
                return byIP
            }
        }

        return nil
    }
}
