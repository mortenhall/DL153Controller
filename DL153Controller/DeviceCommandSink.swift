import Foundation

/// Every outbound change to a stagebox goes through this seam. Only the offline
/// simulator exists; no implementation talks to the network.
enum DeviceCommand: Equatable, Sendable {
    case gain(ChannelID, Double)
    case phantom(ChannelID, Bool)
}

@MainActor protocol DeviceCommandSink: AnyObject {
    func send(_ command: DeviceCommand)
}

/// Offline stand-in for the hardware. It only counts and remembers commands.
@MainActor final class SimulatedDevice: DeviceCommandSink {
    private(set) var sentCount = 0
    private(set) var recentCommands: [DeviceCommand] = []

    func send(_ command: DeviceCommand) {
        sentCount += 1
        recentCommands.append(command)
        if recentCommands.count > 100 { recentCommands.removeFirst() }
    }
}
