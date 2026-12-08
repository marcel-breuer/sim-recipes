import Foundation
@preconcurrency import ImageCaptureCore

@MainActor
final class ImageCaptureCameraService: NSObject, CameraService, CameraPropertyBackend {
    private let browser: ICDeviceBrowser
    private var devicesByID: [String: ICCameraDevice] = [:]
    private var activeCamera: ICCameraDevice?
    private var nextTransactionID: UInt32 = 1

    private(set) var discoveredCameras: [CameraDescriptor] = []
    private(set) var sessionState: CameraSessionState = .disconnected
    private let writeRegistry: CameraRecipeWriteRegistry
    private let cameraModelID: String
    private let firmwareVersion: String?
    var recipeWriteAvailability: CameraRecipeWriteAvailability {
        writeRegistry.availability(modelID: cameraModelID, firmwareVersion: firmwareVersion, slot: .c1, settingKeys: [])
    }

    init(
        browser: ICDeviceBrowser = ICDeviceBrowser(),
        writeRegistry: CameraRecipeWriteRegistry = .production,
        cameraModelID: String = "fujifilm-x-s20",
        firmwareVersion: String? = nil
    ) {
        self.browser = browser
        self.writeRegistry = writeRegistry
        self.cameraModelID = cameraModelID
        self.firmwareVersion = firmwareVersion
        super.init()
        browser.delegate = self
        browser.browsedDeviceTypeMask = ICDeviceTypeMask.camera
    }

    func requestControlAuthorization() async throws {
        let status = await withCheckedContinuation { continuation in
            browser.requestControlAuthorization { status in
                continuation.resume(returning: status)
            }
        }

        guard status == .authorized else {
            throw CameraServiceError.authorizationDenied
        }
    }

    func startDiscovery() {
        browser.start()
    }

    func stopDiscovery() {
        browser.stop()
    }

    func openSession(for cameraID: String) async throws {
        guard let camera = devicesByID[cameraID] else {
            throw CameraServiceError.cameraNotFound(cameraID)
        }

        guard let descriptor = discoveredCameras.first(where: { $0.id == cameraID }),
              descriptor.isX20Candidate else {
            throw CameraServiceError.unsupportedCamera
        }

        sessionState = .opening(cameraID: cameraID)

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                camera.requestOpenSession(options: nil) { error in
                    Task { @MainActor in
                        if let error = error {
                            continuation.resume(throwing: CameraServiceError.underlying(error))
                        } else if !camera.hasOpenSession {
                            continuation.resume(throwing: CameraServiceError.sessionNotOpen)
                        } else {
                            self.activeCamera = camera
                            self.nextTransactionID = 1
                            continuation.resume()
                        }
                    }
                }
            }

            sessionState = .connected(cameraID: cameraID)
        } catch {
            sessionState = .disconnected
            throw error
        }
    }

    func readDeviceInfo() async throws -> PTPResponseHeader {
        let transaction = try await sendReadOnlyPTPCommand(
            PTPCommand.getDeviceInfo(transactionID: nextTransactionID)
        )
        return transaction.header
    }

    func readProperty(_ propertyCode: UInt16) async throws -> Data {
        let command = PTPCommand.getDevicePropValue(
            propertyCode: propertyCode,
            transactionID: nextTransactionID
        )
        let transaction = try await sendReadOnlyPTPCommand(command)
        return transaction.data
    }

    func availableSlots() async throws -> [CameraSlot] {
        guard activeCamera != nil else {
            throw CameraServiceError.sessionNotOpen
        }

        return CameraSlot.allCases
    }

    func readSlotDescriptors(propertyCodes: [UInt16]) async throws -> [CameraSlotDescriptor] {
        let slots = try await availableSlots()
        let snapshot = try? await readCurrentSlotSnapshot(propertyCodes: propertyCodes)

        return CameraSlotDescriptorFactory.make(slots: slots, currentSnapshot: snapshot)
    }

    func readCurrentSlotSnapshot(propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot {
        let selectedSlotData = try await readProperty(0xD18C)
        guard let selectedSlot = selectedSlotData.cameraSlotValue,
              let slot = CameraSlot(rawValue: selectedSlot) else {
            throw CameraServiceError.invalidSlotValue
        }

        var properties: [UInt16: Data] = [:]
        for propertyCode in propertyCodes {
            properties[propertyCode] = try await readProperty(propertyCode)
        }

        return CameraSlotSnapshot(slot: slot, properties: properties)
    }

    func readSelectedSlot(_ slot: CameraSlot, propertyCodes: [UInt16]) async throws -> CameraSlotSnapshot {
        let snapshot = try await readCurrentSlotSnapshot(propertyCodes: propertyCodes)
        guard snapshot.slot == slot else {
            throw CameraServiceError.requestedSlotIsNotSelected(expected: slot, actual: snapshot.slot.rawValue)
        }

        return snapshot
    }

    func transferRecipe(
        _ recipe: RecipeTransport,
        to slot: CameraSlot,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult {
        // The X-S20 vendor-property value encodings are not hardware-verified.
        // Refuse to manufacture a payload instead of claiming a successful write.
        _ = (recipe, slot, confirmation)
        return CameraSlotWriteResult(
            slot: slot, status: .failed, properties: [],
            message: CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription
        )
    }

    func writePreflight(slot: CameraSlot, occupancy: CameraSlotOccupancy, settingKeys: [String]) -> CameraRecipeWritePreflight {
        let profile = writeRegistry.profile(modelID: cameraModelID, firmwareVersion: firmwareVersion)
        let encodings = profile?.slots[slot] ?? [:]
        let writable = settingKeys.filter { encodings[$0] != nil }
        let skipped = settingKeys.filter { encodings[$0] == nil }
        return CameraRecipeWritePreflight(
            slot: slot, occupancy: occupancy,
            availability: writeRegistry.availability(
                modelID: cameraModelID, firmwareVersion: firmwareVersion, slot: slot, settingKeys: settingKeys
            ),
            settingsToWrite: writable,
            skippedSettings: skipped,
            backup: .cannotRestore("The camera slot backup has not been validated; no values can currently be restored.")
        )
    }

    func writeRecipe(
        to slot: CameraSlot,
        properties: [UInt16: Data],
        settingKeys: [String],
        supportedPropertyCodes: Set<UInt16>,
        confirmation: CameraSlotOverwriteConfirmation
    ) async throws -> CameraSlotWriteResult {
        if confirmation.slot != slot { throw CameraServiceError.confirmationDoesNotMatchSlot }
        guard let profile = writeRegistry.profile(modelID: cameraModelID, firmwareVersion: firmwareVersion),
        let encodings = profile.slots[slot],
        writeRegistry.availability(
            modelID: cameraModelID, firmwareVersion: firmwareVersion, slot: slot, settingKeys: settingKeys
        ) == .enabled,
        !properties.isEmpty,
        Set(properties.keys).isSubset(of: Set(settingKeys.compactMap { encodings[$0]?.propertyCode })),
        Set(properties.keys).isSubset(of: supportedPropertyCodes) else {
            return CameraSlotWriteResult(
                slot: slot, status: .failed,
                properties: properties.keys.sorted().map {
                    CameraPropertyWriteDetail(propertyCode: $0, status: .failed, message: CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription)
                },
                message: CameraServiceError.recipeTransferEncodingUnavailable.localizedDescription
            )
        }

        let selectedSlotData = try await readProperty(0xD18C)
        guard let selectedSlot = selectedSlotData.cameraSlotValue else {
            throw CameraServiceError.invalidSlotValue
        }

        guard selectedSlot == slot.rawValue else {
            throw CameraServiceError.requestedSlotIsNotSelected(expected: slot, actual: selectedSlot)
        }

        return try await CameraRecipeWriteCoordinator.write(
            slot: slot, values: properties, confirmation: confirmation, backend: self
        )
    }

    func writeProperty(_ propertyCode: UInt16, value: Data) async throws {
        let command = PTPCommand.setDevicePropValue(
            propertyCode: propertyCode,
            transactionID: nextTransactionID
        )
        let dataContainer = PTPDataContainer(
            code: command.code,
            transactionID: command.transactionID,
            payload: value
        )

        _ = try await sendPTPCommand(command, outData: dataContainer.encoded)
    }

    private func sendReadOnlyPTPCommand(_ command: PTPCommand) async throws -> PTPTransaction {
        try await sendPTPCommand(command, outData: nil)
    }

    private func sendPTPCommand(_ command: PTPCommand, outData: Data?) async throws -> PTPTransaction {
        guard let camera = activeCamera, camera.hasOpenSession else {
            throw CameraServiceError.sessionNotOpen
        }

        guard camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue) else {
            throw CameraServiceError.ptpNotSupported
        }

        nextTransactionID = nextTransactionID == .max ? 1 : nextTransactionID + 1

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PTPTransaction, Error>) in
            camera.requestSendPTPCommand(command.encoded, outData: outData) { response, data, error in
                Task { @MainActor in
                    if let error = error {
                        continuation.resume(throwing: CameraServiceError.underlying(error))
                        return
                    }

                    guard let responseHeader = PTPResponseHeader(data: response) else {
                        continuation.resume(throwing: CameraServiceError.invalidPTPResponse)
                        return
                    }

                    guard responseHeader.responseCode == PTPResponseHeader.successResponseCode else {
                        continuation.resume(throwing: CameraServiceError.unexpectedPTPResponseCode(responseHeader.responseCode))
                        return
                    }

                    guard responseHeader.transactionID == command.transactionID else {
                        continuation.resume(throwing: CameraServiceError.transactionMismatch(
                            expected: command.transactionID,
                            actual: responseHeader.transactionID
                        ))
                        return
                    }

                    continuation.resume(returning: PTPTransaction(header: responseHeader, data: data))
                }
            }
        }
    }

    func closeSession() async throws {
        guard let camera = activeCamera else {
            sessionState = .disconnected
            return
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            camera.requestCloseSession(options: nil) { error in
                Task { @MainActor in
                    self.activeCamera = nil
                    self.sessionState = .disconnected

                    if let error = error {
                        continuation.resume(throwing: CameraServiceError.underlying(error))
                    } else {
                        continuation.resume()
                    }
                }
            }
        }
    }

    private func updateDescriptor(for camera: ICCameraDevice) {
        let descriptor = CameraDescriptor(camera: camera)
        devicesByID[descriptor.id] = camera
        discoveredCameras.removeAll { $0.id == descriptor.id }
        discoveredCameras.append(descriptor)
        discoveredCameras.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func removeDescriptor(for device: ICDevice) {
        let id = device.uuidString
        guard let id else {
            return
        }

        devicesByID.removeValue(forKey: id)
        discoveredCameras.removeAll { $0.id == id }

        if activeCamera?.uuidString == id {
            activeCamera = nil
            sessionState = .disconnected
        }
    }
}

private extension Data {
    var cameraSlotValue: UInt8? {
        switch count {
        case 1:
            return self[0]
        case 2:
            guard let value = readLittleEndianUInt16(at: 0), value <= UInt16(UInt8.max) else {
                return nil
            }
            return UInt8(value)
        default:
            return nil
        }
    }
}

@MainActor extension ImageCaptureCameraService: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else {
            return
        }

        updateDescriptor(for: camera)
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        removeDescriptor(for: device)
    }
}

private extension CameraDescriptor {
    init(camera: ICCameraDevice) {
        let id = camera.uuidString
            ?? "usb-\(camera.usbVendorID)-\(camera.usbProductID)-\(camera.name ?? "camera")"

        self.init(
            id: id,
            name: camera.name ?? camera.productKind ?? "Unknown camera",
            productKind: camera.productKind,
            serialNumber: nil,
            transportType: camera.transportType,
            usbVendorID: camera.usbVendorID,
            usbProductID: camera.usbProductID,
            supportsPTP: camera.capabilities.contains(ICDeviceCapability.cameraDeviceCanAcceptPTPCommands.rawValue)
        )
    }
}
