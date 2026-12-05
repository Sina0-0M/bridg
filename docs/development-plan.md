# Plan and status
1. Environment inspection: done.
2. Architecture and feasibility: done.
3. Android gateway: built and signed; core tested on JVM. **Open:** test on the S23 FE.
4. iOS companion: written. **Open:** compile on macOS (workflow in `.github/workflows/build.yml`), fix any errors, sign, test on iPhone 17.
5. Integration on real devices: **open.** Checklist: pair; discovery over hotspot; SMS in (short, long, Persian); SMS out with status;
   incoming call; missed call; dial; answer; reject; reconnect after Wi-Fi loss; BLE alert with app in background and screen locked; reboot.
