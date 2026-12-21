WATER MONITOR - SETUP

APK (GitHub)
1. Unzip, then upload everything to your repository, including the .github folder.
   If .github does not upload, create .github/workflows/build.yml on GitHub and paste it in.
2. Keep only build.yml in the workflows folder.
3. Actions tab: wait for green, download water-monitor-apk-v2.
4. Uninstall any older copy of the app, then install the APK.

ESP32
1. Open esp32/water_monitor/water_monitor.ino in Arduino IDE.
2. Fill in Wi-Fi name, password, Telegram bot token and chat ID, then upload.
3. Open Serial Monitor at 115200 and note the IP address.
4. In the app, tap settings and enter that address (same Wi-Fi).
5. Calibrate with pH 4 and pH 7 buffers, and clean and muddy water.
