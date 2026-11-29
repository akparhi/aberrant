const asks = "A program running within Aberrant would like to";

/** cmux's set, minus NSSystemExtensionUsageDescription: Aberrant ships no system extension. */
export const usageDescriptions = {
  NSAppBundlesUsageDescription: `${asks} access the contents of other apps.`,
  NSAppDataUsageDescription: `${asks} access data from other apps.`,
  NSAppleEventsUsageDescription: `${asks} use AppleScript.`,
  NSAudioCaptureUsageDescription: `${asks} access your system's audio.`,
  NSBluetoothAlwaysUsageDescription: `${asks} use Bluetooth to discover passkeys and security keys.`,
  NSCalendarsFullAccessUsageDescription: `${asks} read and write your calendars.`,
  NSCalendarsUsageDescription: `${asks} access your calendars.`,
  NSCalendarsWriteOnlyAccessUsageDescription: `${asks} add events to your calendars.`,
  NSCameraUsageDescription: `${asks} use your camera.`,
  NSContactsUsageDescription: `${asks} access your contacts.`,
  NSDesktopFolderUsageDescription: `${asks} access files in your Desktop folder.`,
  NSDocumentsFolderUsageDescription: `${asks} access files in your Documents folder.`,
  NSDownloadsFolderUsageDescription: `${asks} access files in your Downloads folder.`,
  NSFileProviderDomainUsageDescription: `${asks} access files managed by a file provider.`,
  NSLocalNetworkUsageDescription: `${asks} discover devices on your local network.`,
  NSLocationUsageDescription: `${asks} access your location.`,
  NSLocationWhenInUseUsageDescription: `${asks} access your location.`,
  NSMicrophoneUsageDescription: `${asks} use your microphone.`,
  NSMotionUsageDescription: `${asks} access motion data.`,
  NSNetworkVolumesUsageDescription: `${asks} access files on a network volume.`,
  NSPhotoLibraryUsageDescription: `${asks} access your photo library.`,
  NSRemindersFullAccessUsageDescription: `${asks} read and write your reminders.`,
  NSRemindersUsageDescription: `${asks} access your reminders.`,
  NSRemovableVolumesUsageDescription: `${asks} access files on a removable volume.`,
  NSSpeechRecognitionUsageDescription: `${asks} use speech recognition.`,
  NSSystemAdministrationUsageDescription: `${asks} perform system administration tasks.`,
} as const satisfies Record<`NS${string}UsageDescription`, string>;

/**
 * The usage strings to write into a built app's Info.plist: every table entry, plus any other usage key
 * the upstream build carries, renamed, so a key Ghostty adds later still never names Ghostty.
 */
export function usageStrings(plist: object): Record<string, string> {
  const strings: Record<string, string> = { ...usageDescriptions };
  for (const [key, value] of Object.entries(plist)) {
    if (/^NS\w+UsageDescription$/.test(key) && !(key in strings) && typeof value === "string") {
      strings[key] = value.replaceAll("Ghostty", "Aberrant");
    }
  }
  return strings;
}
