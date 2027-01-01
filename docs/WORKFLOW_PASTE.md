# VeloVPN — GitHub workflow একবার বসালেই হবে

নতুন repo তৈরি করে এই file বসাও: `.github/workflows/android.yml`
এরপর version বাড়লেই (pubspec.yaml) নতুন APK নিজে নিজে Release-এ আসবে।

```yaml
name: Android APK
on:
  push:
    branches: [main]
  workflow_dispatch:
permissions:
  contents: write
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Read version
        id: version
        run: |
          VERSION=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//; s/\+.*$//; s/[[:space:]]+$//')
          echo "version=$VERSION" >> "$GITHUB_OUTPUT"
          echo "tag=v$VERSION" >> "$GITHUB_OUTPUT"
          echo "apk=velo-vpn-v$VERSION.apk" >> "$GITHUB_OUTPUT"
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
      - name: Restore Gradle wrapper and launcher icon
        run: |
          flutter create --platforms=android --project-name velo_vpn /tmp/wrapper_src >/dev/null
          cp /tmp/wrapper_src/android/gradlew /tmp/wrapper_src/android/gradlew.bat android/
          mkdir -p android/gradle/wrapper
          cp /tmp/wrapper_src/android/gradle/wrapper/gradle-wrapper.jar android/gradle/wrapper/
          chmod +x android/gradlew
          base64 -d assets/app_icon.png.b64 > /tmp/app_icon.png
          python3 -m pip install --quiet pillow
          python3 - <<'PY'
          from PIL import Image
          img = Image.open('/tmp/app_icon.png').convert('RGB')
          for folder, size in [('mipmap-mdpi',48),('mipmap-hdpi',72),('mipmap-xhdpi',96),('mipmap-xxhdpi',144),('mipmap-xxxhdpi',192)]:
              import os; os.makedirs(f'android/app/src/main/res/{folder}', exist_ok=True)
              img.resize((size,size), Image.LANCZOS).save(f'android/app/src/main/res/{folder}/ic_launcher.png')
          PY
      - run: flutter pub get
      - run: flutter analyze
      - run: flutter test
      - name: Build release APK (arm64)
        run: flutter build apk --release --target-platform android-arm64
      - name: Package and verify
        env:
          APK_NAME: ${{ steps.version.outputs.apk }}
        run: |
          cp build/app/outputs/flutter-apk/app-release.apk "$APK_NAME"
          ls -lh "$APK_NAME"
          sha256sum "$APK_NAME" | tee "$APK_NAME.sha256"
      - name: Publish to GitHub Releases
        uses: softprops/action-gh-release@v2
        with:
          tag_name: ${{ steps.version.outputs.tag }}
          name: VeloVPN ${{ steps.version.outputs.tag }}
          body: |
            VeloVPN — Secure. Fast. Private.
            APK download করে install করুন। Developer: ✦ Asif ✦
          files: |
            ${{ steps.version.outputs.apk }}
            ${{ steps.version.outputs.apk }}.sha256
```
