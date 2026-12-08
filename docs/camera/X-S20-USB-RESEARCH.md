# Fujifilm X-S20 USB/PTP research record

Status: implementation guidance recorded; real-device vendor-property
verification remains required before camera writes are enabled.

## Decision

Use Apple `ImageCaptureCore` as the iOS transport boundary. The application
uses `ICDeviceBrowser` and `ICCameraDevice`, checks the camera's PTP capability,
opens an explicit session, sends PTP commands through
`requestSendPTPCommand`, validates responses, and closes the session on every
exit path.

`ExternalAccessory` is not selected because the documented X-S20 USB workflow
uses USB computer modes and FUJIFILM X Acquire rather than an MFi accessory
protocol.

Evidence:

- [Apple ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore/)
- [Apple ICCameraDevice](https://developer.apple.com/documentation/imagecapturecore/iccameradevice)
- [Apple PTP command API](https://developer.apple.com/documentation/imagecapturecore/iccameradevice/requestsendptpcommand%28_%3Aoutdata%3Acompletion%3A%29)
- [X-S20 Network/USB Setting Menus](https://fujifilm-dsc.com/en/manual/x-s20/connections/network_usb_menu/)
- [X-S20 Saving and Loading Settings](https://fujifilm-dsc.com/en/manual/x-s20/connections/save_load_setting/)

## Confirmed from Fujifilm documentation

The X-S20 documents `USB RAW CONV./BACKUP RESTORE` as the USB connection mode
for saving and loading camera settings with FUJIFILM X Acquire. It documents
`AUTO` and `POWER SUPPLY OFF/COMM ON` as USB power/communication settings and
requires a data-capable USB connection for communication.

The documentation does not publish a third-party API for editing individual
custom-setting slots. Therefore the application must not treat the documented
backup/restore workflow as evidence that recipe-level PTP writes are safe.

## Protocol map

The following standard PTP operation codes are protocol primitives, not proof
that the X-S20 accepts every operation through iOS:

| Operation | Code | Use |
| --- | ---: | --- |
| `GetDeviceInfo` | `0x1001` | Identify the device and enumerate supported operations |
| `OpenSession` | `0x1002` | Start a PTP session |
| `GetDevicePropDesc` | `0x1014` | Read property metadata when supported |
| `GetDevicePropValue` | `0x1015` | Read a property |
| `SetDevicePropValue` | `0x1016` | Candidate write operation; hardware validation required |

Community Fujifilm protocol notes describe provisional vendor properties for
slot selection and image-quality values, including `0xD18C` as a candidate
custom-slot selector. Those codes are retained only as test hypotheses. They
are not enabled as X-S20 write mappings because the referenced hardware was not
an X-S20 validation device.

## Read-only implementation boundary

The current `ImageCaptureCameraService` safely supports:

1. USB camera discovery and X-S20 candidate matching.
2. PTP capability and session checks.
3. Device-info reads and response validation.
4. Reading the currently selected slot and its requested properties.
5. Explicit errors for unsupported devices, malformed responses, and
   transaction mismatches.

The iOS transfer screen keeps recipe writes disabled until the X-S20 firmware,
slot behavior, setting encodings, backup behavior, and read-back recovery are
verified on real hardware. Non-selected slot contents are shown as unknown; the
screen does not imply that an unread slot is empty. A capability preflight is
not permission to write and does not replace a backup of the target slot.

It does not automatically select C1-C4, write a slot selector, encode recipe
values, or report a successful recipe transfer. This is intentional until the
hardware plan below is completed.

## Recipe-write safeguards (software only; hardware validation not performed)

`CameraRecipeWriteRegistry.production` is intentionally empty. A write profile
must match the exact camera model and firmware and list each writable custom
slot plus each setting's validated property code and encoding identifier. The
registry rejects an unknown model, firmware, slot, or setting with a specific
reason. Catalog compatibility or PTP support is not evidence for a write
encoding.

The transfer preflight names the target slot, whether its contents are known
occupied, empty, or unknown, settings that can be written, settings skipped
because they are not validated, and whether a backup can be restored. The UI
requires confirmation for the selected slot. Before any mutation, the writer
reads and retains all original property values; if any read fails, it reports
that the slot cannot be restored and does not write. Each property write is
read back and compared byte-for-byte. A mismatch or rejected write is failed
when read-back confirms the original values were restored; a disconnect or
other interruption without that evidence is unknown. Only a full matching
read-back is verified.

No model, firmware, slot, property code, or setting encoding is currently in
the production registry. The implementation and injected tests do not count as
hardware evidence. Keep writes disabled until the record below is completed
for a real camera and reviewed.

### Hardware validation record — NOT YET PERFORMED

- Camera model:
- Camera firmware version:
- iPhone / iOS version:
- Connection mode and USB cable:
- Sacrificial custom slot:
- Settings and raw property codes/encodings tested:
- Original slot backup captured and independently restored:
- Read-back values and comparison result:
- Failure behavior (rejection, partial write, disconnect):
- Recovery / rollback read-back result:
- Raw PTP request and response evidence location:
- Validation date and reviewer:

## Hardware validation plan

Record the camera firmware, iPhone/iOS version, cable, USB mode, device
identifiers, and each raw response. Then:

1. Configure `USB RAW CONV./BACKUP RESTORE` and `POWER SUPPLY OFF/COMM ON`.
2. Verify discovery, session open, `GetDeviceInfo`, and clean session close.
3. Read the supported-property list and C1-C4 without changing the camera.
4. Compare decoded values with the camera UI and FUJIFILM X Acquire backup.
5. Back up the original settings before any write experiment.
6. Test one sacrificial slot/property, read it back, and record the result.
7. Test invalid values, disconnects, partial writes, and rollback.
8. Restore the original settings and verify restoration on the camera.

If a target slot cannot be backed up or its contents cannot be read, keep the
write disabled and tell the user what recovery is unavailable. Do not treat the
camera's whole-settings backup workflow as a slot-level backup unless that
behavior has been independently observed and verified.

No write should be enabled from a successful PTP response alone. A transfer
success requires confirmed application of the value and read-back evidence.

## Go/no-go recommendation

Go for the `ImageCaptureCore` read-only prototype and transport-independent
service tests. No-go for production recipe writes until an X-S20 has verified
property support, value encodings, slot behavior, and rollback behavior. ISO
and exposure-compensation recommendation mappings are also unresolved and
must remain local-only until independently verified.

The longer research notes and source links remain in
`docs/CAMERA_USB_PTP_RESEARCH.md`.
