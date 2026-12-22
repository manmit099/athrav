# Water Monitor

Flutter Android app for viewing ESP32 river-water screening readings.

## Files
- `main.dart` — app source. The GitHub Actions workflow finds this file and copies it into `lib/main.dart`.
- `.github/workflows/build.yml` — builds a release APK on GitHub Actions.

## Build without Android Studio
1. Create a GitHub repository.
2. Upload `main.dart` to the repository root.
3. Upload `.github/workflows/build.yml` to the same path.
4. Open the Actions tab and wait for the workflow to finish.
5. Download the `Water-Monitor-APK` artifact and extract `app-release.apk`.

## ESP32
Configure the ESP32 address in the app. The endpoint must return JSON at `http://ESP32-IP/data`.

The score is a screening indicator, not a measured pollutant percentage. Confirm water quality with laboratory testing.
