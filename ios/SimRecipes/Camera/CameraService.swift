import Foundation

struct CameraDescriptor: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let productKind: String?
    let serialNumber: String?
    let transportType: String?
    let usbVendorID: Int32
    let usbProductID: Int32
    let supportsPTP: Bool

    var isX20Candidate: Bool {
        guard supportsPTP,
              transportType == "USB",
              usbVendorID > 0,
              usbProductID > 0 else {
            return false
        }

        let normalizedName = name
            .lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")

        return normalizedName.contains("xs20")
    }
}

enum CameraSessionState: Equatable, Sendable {
    case disconnected
    case opening(cameraID: String)
    case connected(cameraID: String)
}

enum CameraRecipeWriteAvailability: Equatable, Sendable {
    case enabled
    case blocked(reason: String)

    var blockingReason: String? {
        guard case let .blocked(reason) = self else { return nil }
        return reason
    }
}

struct CameraValidatedPropertyEncoding: Equatable, Sendable {
    let propertyCode: UInt16
    let encodingID: String
}

struct CameraValidatedWriteProfile: Equatable, Sendable {
    let modelID: String
    let firmwareVersion: String
    let slots: [CameraSlot: [String: CameraValidatedPropertyEncoding]]
}

struct CameraRecipeWriteRegistry: Equatable, Sendable {
    let profiles: [CameraValidatedWriteProfile]
    static let production = CameraRecipeWriteRegistry(profiles: [])

    func profile(modelID: String, firmwareVersion: String?) -> CameraValidatedWriteProfile? {
        guard let firmwareVersion else { return nil }
        return profiles.first { $0.modelID == modelID && $0.firmwareVersion == firmwareVersion }
    }

    func availability(
        modelID: String,
        firmwareVersion: String?,
        slot: CameraSlot,
        settingKeys: [String]
    ) -> CameraRecipeWriteAvailability {
        guard let profile = profile(modelID: modelID, firmwareVersion: firmwareVersion) else {
            let reason = profiles.contains(where: { $0.modelID == modelID })
                ? "Firmware \(firmwareVersion ?? "unknown") is not validated for camera model \(modelID)."
                : "Camera model \(modelID) has no validated write profile."
            return .blocked(reason: reason)
        }
        guard let settings = profile.slots[slot] else {
            return .blocked(reason: "Slot C\(slot.rawValue) is not validated for writes.")
        }
        let missing = settingKeys.filter { settings[$0] == nil }
        guard missing.isEmpty else {
            return .blocked(reason: "Write encodings are not validated for: \(missing.joined(separator: ", ")).")
        }
        return .enabled
    }
}

enum CameraSlotOccupancy: Equatable, Sendable {
    case occupied
    case empty
    case unknown

    var title: String {
        switch self { case .occupied: "occupied"; case .empty: "empty"; case .unknown: "contents unknown" }
    }
}

enum CameraBackupAvailability: Equatable, Sendable {
    case captured
    case cannotRestore(String)
}

struct CameraRecipeWritePreflight: Equatable, Sendable {
    let slot: CameraSlot
    let occupancy: CameraSlotOccupancy
    let availability: CameraRecipeWriteAvailability
    let settingsToWrite: [String]
    let skippedSettings: [String]
    let backup: CameraBackupAvailability
}

struct CameraPropertyWriteDetail: Equatable, Sendable {
    enum Status: Equatable, Sendable { case verified, failed, unknown }
    let propertyCode: UInt16
    let status: Status
    let message: String?

    var title: String {
        switch status { case .verified: "verified"; case .failed: "failed"; case .unknown: "unknown" }
    }
}

struct CameraSlotWriteResult: Equatable, Sendable {
    enum Status: Equatable, Sendable { case verified, failed, unknown }
    let slot: CameraSlot
    let status: Status
    let properties: [CameraPropertyWriteDetail]
    let message: String?

    var title: String {
        switch status { case .verified: "verified"; case .failed: "failed"; case .unknown: "unknown" }
    }
    var symbol: String {
        switch status { case .verified: "checkmark.circle.fill"; case .failed: "xmark.circle.fill"; case .unknown: "questionmark.circle.fill" }
    }
}

@MainActor
protocol CameraPropertyBackend: AnyObject {
    func readProperty(_ propertyCode: UInt16) async throws -> Data
    func writeProperty(_ propertyCode: UInt16, value: Data) async throws
}

@MainActor
enum CameraRecipeWriteCoordinator {
    static func write(
        slot: CameraSlot,
        values: [UInt16: Data],
        confirmation: CameraSlotOverwriteConfirmation,
        backend: any CameraPropertyBackend
    ) async throws -> CameraSlotWriteResult {
        if let error = CameraSlotWriteValidator.validationError(
            slot: slot,
            properties: values,
            supportedPropertyCodes: Set(values.keys),
            confirmation: confirmation
        ) { throw error }

        var backup: [UInt16: Data] = [:]
        do {
            for code in values.keys.sorted() { backup[code] = try await backend.readProperty(code) }
        } catch {
            return CameraSlotWriteResult(
                slot: slot, status: .failed,
                properties: values.keys.sorted().map {
                    CameraPropertyWriteDetail(propertyCode: $0, status: .failed, message: "Backup failed; this property was not written.")
                },
                message: "Backup could not be captured; no values were written and the original slot cannot be restored: \(error.localizedDescription)"
            )
        }

        for code in values.keys.sorted() {
            guard let value = values[code] else { continue }
            do {
                try await backend.writeProperty(code, value: value)
                guard try await backend.readProperty(code) == value else {
                    throw CameraServiceError.propertyVerificationFailed(code)
                }
            } catch {
                let restored = await restore(backup, using: backend)
                let status: CameraSlotWriteResult.Status = restored ? .failed : .unknown
                let propertyStatus: CameraPropertyWriteDetail.Status = restored ? .failed : .unknown
                return CameraSlotWriteResult(
                    slot: slot, status: status,
                    properties: values.keys.sorted().map {
                        CameraPropertyWriteDetail(propertyCode: $0, status: propertyStatus, message: restored ? "The requested value was not applied; the original was restored." : error.localizedDescription)
                    },
                    message: restored ? "Write failed and original values were read back after restoration." : "Write outcome is unknown; original values could not be confirmed after interruption."
                )
            }
        }
        return CameraSlotWriteResult(
            slot: slot, status: .verified,
            properties: values.keys.sorted().map { CameraPropertyWriteDetail(propertyCode: $0, status: .verified, message: nil) },
            message: "Original values were backed up; every written value matched camera read-back."
        )
    }

    private static func restore(_ values: [UInt16: Data], using backend: any CameraPropertyBackend) async -> Bool {
        for code in values.keys.sorted() {
            guard let value = values[code] else { continue }
            do {
                try await backend.writeProperty(code, value: value)
            } catch {
                // Read-back below decides whether the original value is restored.
            }
            do {
                guard try await backend.readProperty(code) == value else { return false }
            } catch { return false }
        }
        return true
    }
}

enum CameraSlot: UInt8, CaseIterable, Sendable {
    case c1 = 1
    case c2 = 2
    case c3 = 3
    case c4 = 4
}

struct CameraSlotSnapshot: Equatable, Sendable {
    let slot: CameraSlot
    let properties: [UInt16: Data]
}

enum CameraSlotReadState: Equatable, Sendable {
    case notSelected
    case readable(propertyCount: Int)
}

struct CameraSlotDescriptor: Equatable, Identifiable, Sendable {
    let slot: CameraSlot
    let name: String?
    let readState: CameraSlotReadState

    var id: UInt8 { slot.rawValue }
}

enum CameraSlotDescriptorFactory {
    static func make(
        slots: [CameraSlot],
        currentSnapshot: CameraSlotSnapshot?
    ) -> [CameraSlotDescriptor] {
        slots.map { slot in
            if let currentSnapshot, currentSnapshot.slot == slot {
                return CameraSlotDescriptor(
                    slot: slot,
                    name: nil,
                    readState: .readable(propertyCount: currentSnapshot.properties.count)
                )
            }

            return CameraSlotDescriptor(slot: slot, name: nil, readState: .notSelected)
        }
    }
}

struct CameraSlotOverwriteConfirmation: Equatable, Sendable {
    let slot: CameraSlot

    init(slot: CameraSlot) {
        self.slot = slot
    }
}

enum CameraSlotWriteValidator {
    static func validationError(
        slot: CameraSlot,
        properties: [UInt16: Data],
        supportedPropertyCodes: Set<UInt16>,
        confirmation: CameraSlotOverwriteConfirmation
    ) -> CameraServiceError? {
        guard confirmation.slot == slot else {
            return .confirmationDoesNotMatchSlot
        }

        guard !properties.isEmpty else {
            return .noPropertiesToWrite
        }

        guard !properties.keys.contains(0xD18C) else {
            return .slotSelectorWriteForbidden
        }

        if let unsupportedProperty = properties.keys.first(where: { !supportedPropertyCodes.contains($0) }) {
            return .unsupportedProperty(unsupportedProperty)
        }

        return nil
    }
}

enum CameraServiceError: LocalizedError {
    case authorizationDenied
    case cameraNotFound(String)
    case unsupportedCamera
    case sessionNotOpen
    case ptpNotSupported
    case invalidSlotValue
    case requestedSlotIsNotSelected(expected: CameraSlot, actual: UInt8)
    case confirmationDoesNotMatchSlot
    case noPropertiesToWrite
    case unsupportedProperty(UInt16)
    case slotSelectorWriteForbidden
    case propertyVerificationFailed(UInt16)
    case rollbackFailed
    case invalidPTPResponse
    case unexpectedPTPResponseCode(UInt16)
    case transactionMismatch(expected: UInt32, actual: UInt32)
    case recipeTransferEncodingUnavailable
    case underlying(Error)

    var errorDescription: String? {
        switch self {
        case .authorizationDenied:
            "Camera access was not authorized."
        case let .cameraNotFound(id):
            "Camera \(id) is no longer connected."
        case .unsupportedCamera:
            "The connected camera is not a Fujifilm X-S20 candidate."
        case .sessionNotOpen:
            "The camera session is not open."
        case .ptpNotSupported:
            "The camera does not report PTP command support."
        case .invalidSlotValue:
            "The camera returned an invalid custom-slot value."
        case let .requestedSlotIsNotSelected(expected, actual):
            "The camera has slot C\(actual) selected instead of \(expected)."
        case .confirmationDoesNotMatchSlot:
            "The overwrite confirmation does not match the requested slot."
        case .noPropertiesToWrite:
            "The recipe does not contain any camera properties to write."
        case let .unsupportedProperty(propertyCode):
            "Property 0x\(String(propertyCode, radix: 16)) is not supported by the camera capability set."
        case .slotSelectorWriteForbidden:
            "The slot selector cannot be written by the recipe transfer operation."
        case let .propertyVerificationFailed(propertyCode):
            "Property 0x\(String(propertyCode, radix: 16)) did not match after read-back."
        case .rollbackFailed:
            "The camera rejected a rollback while recovering from a partial transfer."
        case .invalidPTPResponse:
            "The camera returned an invalid PTP response."
        case let .unexpectedPTPResponseCode(code):
            "The camera rejected the PTP command with response code 0x\(String(code, radix: 16))."
        case let .transactionMismatch(expected, actual):
            "The PTP transaction ID did not match (expected \(expected), received \(actual))."
        case .recipeTransferEncodingUnavailable:
            "This camera adapter cannot safely encode the recipe settings yet. No camera values were changed."
        case let .underlying(error):
            error.localizedDescription
        }
    }
}

@MainActor
protocol CameraService: AnyObject {
    var discoveredCameras: [CameraDescriptor] { get }
    var sessionState: CameraSessionState { get }
    var recipeWriteAvailability: CameraRecipeWriteAvailability { get }

    func requestControlAuthorization() async throws
    func startDiscovery()
    func stopDiscovery()
    func openSession(for cameraID: String) async throws
    func readDeviceInfo() async throws -> PTPResponseHeader
    func readProperty(_ propertyCode: UInt16) async throws -> Data
    func availableSlots() async throws -> [CameraSlot]
    func readSlotDescriptors(propertyCodes: [UInt16]) async throws -> [CameraSlotDescriptor]
    func readCurrentSlotSnapshot(propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot
    func readSelectedSlot(_ slot: CameraSlot, propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot
    func transferRecipe(
        _ recipe: RecipeTransport,
        to slot: CameraSlot,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult
    func writePreflight(slot: CameraSlot, occupancy: CameraSlotOccupancy, settingKeys: [String]) -> CameraRecipeWritePreflight
    func writeRecipe(
        to slot: CameraSlot,
        properties: [UInt16: Data],
        settingKeys: [String],
        supportedPropertyCodes: Set<UInt16>,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult
    func closeSession() async throws
}
