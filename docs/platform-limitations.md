# Platform limitations (investigated before implementation)

## Cellular call audio
- `VOICE_CALL`, `VOICE_UPLINK`, `VOICE_DOWNLINK` audio sources require `CAPTURE_AUDIO_OUTPUT`, a signature/privileged permission.
- There is no public API to inject audio into the uplink of a cellular call.
- Recording through the microphone while on speaker is not a bridge: it is one-way at best, echo-prone and often silenced.
- iPhone offers no public API to act as a Bluetooth hands-free (HFP) headset for another phone.
- Conclusion: a two-way bridge is not possible for an ordinary app without root. This is an analysis of the APIs; no on-device experiment was run.
- Real alternative: talk on the Samsung, or on a Bluetooth headset paired with the Samsung, while controlling the call from the iPhone.

## Android
- SMS_RECEIVED and PHONE_STATE are delivered to manifest receivers; no default-SMS role is needed to receive or send.
- The caller number needs READ_CALL_LOG. `PHONE_STATE` is used instead of TelephonyCallback because it carries the number.
- Whether an outgoing call was answered is not exposed to ordinary apps.
- Sideloaded apps may need "Allow restricted settings" before SMS permissions can be granted. Samsung Auto Blocker blocks APK installation.
- Doze and Samsung battery management can delay a background service; exclude the app from battery optimisation.
- No third-party hotspot control.
- Developer verification: enforced from 30 September 2026 in Brazil, Indonesia, Singapore and Thailand, global from 2027. Unverified apps will then need the advanced flow or ADB.

## iOS
- A suspended app cannot keep a TCP socket alive. PushKit/APNs need a paid developer account and a server reaching Apple.
- BLE central background mode can wake the app briefly. It does not work after the user force-quits the app, and delivery is not guaranteed.
- CallKit is for the app's own VoIP calls; it cannot carry cellular audio.
- A free Apple ID signature expires after 7 days and allows 3 sideloaded apps. Developer Mode must be on.
- Building requires Xcode on macOS.
