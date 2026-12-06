# Feature matrix

Test levels: **JVM** = automated test on the build machine. **Built** = compiles into the APK, never run on a device.
**Written** = iOS source, never compiled.

| Feature | Class | Android | iOS |
|---|---|---|---|
| Pairing, encrypted transport, replay protection | Supported | JVM | Written |
| Offline queueing, resync, duplicate prevention | Supported | JVM | Written |
| Receive SMS, multipart | Supported | Built | Written |
| Send SMS, sent/delivered status | Supported (delivery report depends on operator) | Built | Written |
| Incoming call state and number | Supported while iPhone app is open | Built (state logic: JVM) | Written |
| Alerts while iPhone app is suspended (BLE) | Experimental | Built | Written |
| Answer / reject / end on Samsung | Restricted (audio stays on Samsung) | Built | Written |
| Dial from iPhone | Restricted (audio stays on Samsung) | Built | Written |
| Automatic discovery (mDNS) | Supported, manual IP as fallback | Built | Written |
| Hotspot | Manual; app opens settings and shows state | Built | Written |
| Cellular call audio on iPhone | Not possible | none | none |
| CallKit / PushKit | Not used | none | none |
| VoIP calling between the phones | Not built (cannot reach cellular callers) | none | none |
| Contact names (from Samsung, synced over Wi-Fi) | Supported | JVM (transfer) | Written |
| Unread badges, search, delete conversation, copy code | Supported | none | Written |
| Reply from notification, quick "call you later" SMS | Experimental (needs connection within ~20 s) | none | Written |
| USSD codes | Experimental (Android 8+, operator dependent) | Built | Written |
| SMS history from before installation | Not built (would need READ_SMS) | none | none |
