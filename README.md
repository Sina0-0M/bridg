# DualPhone Bridge
- `android/` gateway. `./test.sh` runs tests, `KEYPASS=... ./build.sh` builds `dist/DPB-Gateway-1.0.0.apk`.
- `ios/` companion Xcode project (`generate_project.py` regenerates it).
- `.github/workflows/build.yml` builds the unsigned iOS IPA on macOS and a test APK on Ubuntu.
- `docs/` architecture, feature matrix, limitations, protocol, plan.
