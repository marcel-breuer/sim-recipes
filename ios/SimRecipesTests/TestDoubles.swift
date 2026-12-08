import Foundation
@testable import SimRecipes

final class StubAPIClient: APIClient {
    private var responses: [Any]
    private(set) var requests: [String] = []
    private(set) var queryItemRequests: [[URLQueryItem]] = []

    init(responses: [Any] = []) {
        self.responses = responses
    }

    func send<Response: Decodable>(
        _ request: APIRequest,
        responseType: Response.Type
    ) async throws -> Response {
        requests.append(request.path)
        queryItemRequests.append(request.queryItems)
        guard !responses.isEmpty else {
            throw APIClientError.invalidResponse
        }

        let response = responses.removeFirst()
        guard let response = response as? Response else {
            throw APIClientError.decoding(
                NSError(domain: "StubAPIClient", code: 1, userInfo: nil)
            )
        }

        return response
    }

    func download(_ request: APIRequest) async throws -> Data {
        throw APIClientError.invalidResponse
    }
}

actor BlockingPreviewRenderer: RecipePreviewRendering {
    private var continuation: CheckedContinuation<RecipePreviewResult, Error>?

    func render(
        imageData: Data,
        settings: [RecipeSettingTransport],
        capabilities: [CameraCapabilityTransport]
    ) async throws -> RecipePreviewResult {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func finish(with result: RecipePreviewResult) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

final class MemoryCredentialStore: CredentialStore {
    var data: Data?

    func read() throws -> Data? {
        data
    }

    func write(_ data: Data) throws {
        self.data = data
    }

    func delete() throws {
        data = nil
    }
}

@MainActor
final class StubCameraService: CameraService {
    var discoveredCameras: [CameraDescriptor]
    var sessionState: CameraSessionState = .disconnected
    var recipeWriteAvailability: CameraRecipeWriteAvailability = .enabled
    var slots: [CameraSlot] = CameraSlot.allCases
    var currentSnapshot = CameraSlotSnapshot(slot: .c1, properties: [:])
    var transferError: Error?
    private(set) var transferredRecipeID: String?

    init(discoveredCameras: [CameraDescriptor] = []) {
        self.discoveredCameras = discoveredCameras
    }

    func requestControlAuthorization() async throws {}
    func startDiscovery() {}
    func stopDiscovery() {}
    func openSession(for cameraID: String) async throws {
        sessionState = .connected(cameraID: cameraID)
    }
    func readDeviceInfo() async throws -> PTPResponseHeader {
        PTPResponseHeader(length: 12, type: 3, responseCode: 0x2001, transactionID: 1)
    }
    func readProperty(_ propertyCode: UInt16) async throws -> Data { Data([0]) }
    func availableSlots() async throws -> [CameraSlot] { slots }
    func readSlotDescriptors(propertyCodes: [UInt16]) async throws -> [CameraSlotDescriptor] {
        CameraSlotDescriptorFactory.make(slots: slots, currentSnapshot: currentSnapshot)
    }
    func readCurrentSlotSnapshot(propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot {
        currentSnapshot
    }
    func readSelectedSlot(_ slot: CameraSlot, propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot {
        currentSnapshot
    }
    func transferRecipe(
        _ recipe: RecipeTransport,
        to slot: CameraSlot,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult {
        if let transferError {
            throw transferError
        }
        transferredRecipeID = recipe.id
        return CameraSlotWriteResult(slot: slot, status: .verified, properties: [], message: nil)
    }
    func writePreflight(slot: CameraSlot, occupancy: CameraSlotOccupancy, settingKeys: [String]) -> CameraRecipeWritePreflight {
        CameraRecipeWritePreflight(slot: slot, occupancy: occupancy, availability: .enabled, settingsToWrite: settingKeys, skippedSettings: [], backup: .captured)
    }
    func writeRecipe(
        to slot: CameraSlot,
        properties: [UInt16: Data],
        settingKeys: [String],
        supportedPropertyCodes: Set<UInt16>,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult {
        CameraSlotWriteResult(
            slot: slot, status: .verified,
            properties: properties.keys.map { CameraPropertyWriteDetail(propertyCode: $0, status: .verified, message: nil) },
            message: nil
        )
    }
    func closeSession() async throws {
        sessionState = .disconnected
    }
}

@MainActor
final class FakeCameraPropertyBackend: CameraPropertyBackend {
    var values: [UInt16: Data]
    var events: [String] = []
    var failBackupFor: UInt16?
    var mismatchReadbackOnceFor: UInt16?
    var disconnectAfterWrite = false
    private var didMismatch = false
    private var disconnected = false
    private var writtenCodes: Set<UInt16> = []

    init(values: [UInt16: Data] = [:]) { self.values = values }

    func readProperty(_ propertyCode: UInt16) async throws -> Data {
        events.append("read:\(propertyCode)")
        if disconnected || failBackupFor == propertyCode { throw CameraServiceError.sessionNotOpen }
        if mismatchReadbackOnceFor == propertyCode, writtenCodes.contains(propertyCode), !didMismatch {
            didMismatch = true
            return Data([0xFF])
        }
        guard let value = values[propertyCode] else { throw CameraServiceError.invalidPTPResponse }
        return value
    }

    func writeProperty(_ propertyCode: UInt16, value: Data) async throws {
        events.append("write:\(propertyCode)")
        if disconnected { throw CameraServiceError.sessionNotOpen }
        values[propertyCode] = value
        writtenCodes.insert(propertyCode)
        if disconnectAfterWrite { disconnected = true }
    }
}
