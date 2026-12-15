# PolyVoice Glass

Cross-platform Flutter voice and text translator for **English (`en`)**, **Urdu (`ur`)**, **Uzbek (`uz`)**, and **Russian (`ru`)** targeting **Android** and **Windows** from a single shared Dart/Flutter codebase.

---

## Part 1: Guide for People (Easiest Ways to Build & Run)

### Option A: Build Automatically on GitHub (No Tools Needed on Your PC)
If you want ready-to-install Android APKs and Windows executables without installing Android Studio or Visual Studio:

1. **Upload this folder to a GitHub repository** (push to `main` or `master`).
2. Open your repository on GitHub and click the **Actions** tab.
3. Wait for the **Build PolyVoice Glass (Android & Windows)** workflow to finish (or click **Run workflow** manually).
4. Scroll down to **Artifacts** at the bottom of the completed workflow run:
   - **`polyvoice-android-apk`**:
     - Contains **`polyvoice-android.apk`**, a single universal APK for arm64-v8a, armeabi-v7a, and x86_64. Download it on your Android phone and install it.
   - **`polyvoice-windows-x64`**:
     - Unzip the folder on Windows and double-click **`polyvoice_glass.exe`** (keep `sentencepiece_bridge.dll` and all `.dll` files in the same folder).

---

### Option B: Build Yourself on Your Computer

#### Prerequisites
1. Install **Git** and **Flutter SDK** (`>= 3.47.0`, tested with `3.50.3`, Dart `>= 3.5.0`):
   - Verify with: `flutter doctor`
2. **If building for Android:**
   - Install **Android Studio** (or Android Command-line Tools).
   - Inside Android Studio → **SDK Manager → SDK Tools**, install:
     - **Android SDK Platform 35**
     - **NDK (Side by side)** version **`28.2.13676358`**
     - **CMake** version **`3.22.1`** (or newer)
   - Accept licenses: `flutter doctor --android-licenses`
3. **If building for Windows:**
   - Install **Visual Studio 2022** (Community is free) with the **Desktop development with C++** workload checked (includes MSVC + CMake + Windows 10/11 SDK).

#### Commands to Build & Run
Run these commands from the project root folder:

```bash
# 1. Download Dart/Flutter packages
flutter pub get

# 2. Check code health & run unit tests
flutter analyze
flutter test

# 3. Build Android APKs (split by CPU architecture)
flutter build apk --release --split-per-abi
# Output APKs: build/app/outputs/flutter-apk/

# 4. Build Windows x64 app (includes sentencepiece_bridge.dll)
flutter build windows --release
# Output folder: build/windows/x64/runner/Release/
```

To run directly on a connected Android phone or Windows PC in debug/release mode:
```bash
flutter run -d windows
flutter run -d <your-android-device-id>
```

---

### First-Time App Setup (After Installing)
1. **Download the Offline Pack:**
   - Open **PolyVoice Glass**, tap **Setup** (top-right cloud icon or banner), and tap **Download Offline Pack**.
   - Keep internet on once to download the translation model and the offline voice models (~900 MB total) into the app's private storage folder. Afterward, translation, voice input, and spoken playback work **100% offline** for **English, Urdu, Uzbek, and Russian**.
   - Voice input uses Whisper base INT8. Spoken playback uses Piper VITS voices (English, Urdu, Russian, and Uzbek).
   - The app keeps system speech input/output as a fallback if the offline voice pack is not downloaded yet.

---

## Part 2: Instructions for AI / Build Agents

If an AI coding agent or CI runner is modifying, validating, or building this project, follow these exact rules and contracts:

### 1. Repository Map
- `lib/main.dart`: App entry point, `SharedPreferences` language persistence, auto-loading existing offline models on startup.
- `lib/models/translation_models.dart`: `AppLanguage` (`en`, `ur`, `uz`, `ru`, RTL flag for Urdu), `ConversationTurnState`, `VoiceInputMode`, `ModelArtifactSpec`, `DownloadProgressSnapshot`.
- `lib/services/model_download_service.dart`: Resumable HTTP downloader saving translation and offline voice models to `getApplicationSupportDirectory()/polyvoice_models/` with pinned SHA-256 verification, `.tar.bz2` extraction for Piper voices, and automatic retry on mismatch/corruption.
- `lib/services/sentencepiece_ffi.dart`: `dart:ffi` wrapper for `libsentencepiece_bridge.so` (Android) / `sentencepiece_bridge.dll` (Windows) plus Fairseq/M2M100 token ID mapping (`vocab.json` + deterministic Fairseq offset fallback).
- `lib/services/m2m100_onnx_service.dart`: Long-lived worker `Isolate` running `flutter_onnxruntime` (`OrtSession`) encoder + autoregressive decoder loop.
- `lib/services/offline_voice_engine.dart`: Offline speech-to-text (Whisper base INT8 via `sherpa_onnx`) and offline text-to-speech (Piper VITS via `sherpa_onnx`), including runtime metadata/token preparation for the Uzbek Piper voice.
- `lib/services/voice_io_service.dart`: Turn-based controller (`idle -> listening -> translating -> speaking -> idle`) recording 16 kHz PCM with `record`, transcribing offline, and playing generated WAV audio with `audioplayers`; keeps `speech_to_text` / `flutter_tts` fallback.
- `native/sentencepiece_bridge/`: C++17 wrapper (`sentencepiece_bridge.h`, `sentencepiece_bridge.cpp`, `CMakeLists.txt`) fetching `google/sentencepiece` `v0.2.0` via CMake `FetchContent`.
- `android/`: Gradle Kotlin DSL (`android/app/build.gradle.kts`) wired to `native/sentencepiece_bridge/CMakeLists.txt` via `externalNativeBuild`, ProGuard rules (`android/app/proguard-rules.pro`), and `AndroidManifest.xml`.
- `windows/`: Win32 Flutter runner (`windows/CMakeLists.txt`) compiling and installing `sentencepiece_bridge.dll` beside `polyvoice_glass.exe`.

### 2. Critical Implementation Invariants (Do Not Break)
1. **Never bundle `.onnx` or `.model` weights in `pubspec.yaml` `assets/`:** Weights must remain downloaded on demand into `getApplicationSupportDirectory()`.
2. **Isolate Binary Messenger:** `BackgroundIsolateBinaryMessenger.ensureInitialized(rootToken)` MUST remain the first call inside `_onnxWorkerEntryPoint` before invoking `OnnxRuntime()` / `OrtSession`.
3. **ONNX Tensor Types & Memory Disposal:** Token IDs and attention masks passed to `OrtValue.fromList` MUST use `Int64List.fromList(...)` (not plain `List<int>`, which can mismatch `tensor(int64)`). Every `OrtValue` input/output tensor MUST be `.dispose()`d inside `try/finally`, and sessions closed with `session.close()`.
4. **Android Native Build (`jniLibs` vs `externalNativeBuild`):** `android/app/build.gradle.kts` already builds `sentencepiece_bridge` automatically via `externalNativeBuild`. Do NOT also place prebuilt `.so` files in `android/app/src/main/jniLibs/` unless you remove `externalNativeBuild` from `build.gradle.kts`, otherwise Gradle will fail with duplicate native library packaging errors.
5. **Android Release Shrinking & Queries:** Keep `-keep class ai.onnxruntime.** { *; }` in `android/app/proguard-rules.pro` and keep `<queries>` for `TTS_SERVICE` and `RecognitionService` in `AndroidManifest.xml` (required on Android 11+ / API 30+).
6. **CMake Internet Access on First Native Build:** `native/sentencepiece_bridge/CMakeLists.txt` downloads `google/sentencepiece` `v0.2.0` via `FetchContent` during the first CMake configure step. Ensure outbound GitHub access is available (or pre-populate `FETCHCONTENT_SOURCE_DIR_SENTENCEPIECE`).
7. **Echo Prevention:** `VoiceIoService` must always stop the microphone (`record` / `speech_to_text`) before starting TTS generation/playback (`sherpa_onnx` / `flutter_tts`) and wait for playback completion before transitioning back to `idle` or `listening`.
8. **Voice Model Files:** Do not bundle `.onnx` voice weights in assets. `OfflineVoiceEngine.voiceModelsAvailable()` expects `voice/whisper/` and `voice/tts/{en,ur,ru,uz}/` under the downloaded model directory. Uzbek uses the raw Piper model plus JSON config; the engine creates `uz_UZ-cv30fd02-sherpa.onnx` and `uz_tokens.txt` on first use.

### 3. Agent Verification Sequence
After making code changes, an agent with Flutter SDK installed should run:
```bash
flutter pub get
flutter analyze
flutter test
# On Linux/macOS/Windows with Android SDK + NDK 28.2.13676358:
flutter build apk --release --split-per-abi
# On Windows with MSVC C++ toolchain:
flutter build windows --release
```

---

## Part 3: Model Hosting, Checksums & Platform Notes

### Model Hosting URLs & SHA-256 Verification
By default, `ModelDownloadService.defaultBaseUrl` points to:
```text
https://huggingface.co/Xenova/m2m100_418M/resolve/main
```

You can point the downloader to your own Hugging Face repo or GitHub Release in three ways:
1. Update `defaultBaseUrl` and `expectedSha256` on each `ModelArtifactSpec` inside `lib/services/model_download_service.dart`.
2. Pass `--dart-define=MODEL_BASE_URL=https://your-mirror.example.com/m2m100` at build time.
3. Change the URL at runtime inside **Setup → Model & Engine Status (Advanced)**.

The downloader validates integrity automatically using:
- The pinned `expectedSha256` (real file SHA-256 / Git LFS OID) on every `ModelArtifactSpec`, OR
- An optional `checksums.json` manifest hosted at `<baseUrl>/checksums.json` (`{"encoder_model_quantized.onnx": "<64-hex>", ...}`), OR
- Hugging Face Git-LFS `x-linked-etag` SHA-256 response headers (never the plain CDN `etag`, which can be a Xet hash).

Offline voice model sources:
- Speech-to-text: `https://huggingface.co/csukuangfj/sherpa-onnx-whisper-base` (`base-encoder.int8.onnx`, `base-decoder.int8.onnx`, `base-tokens.txt`).
- English/Urdu/Russian TTS: `vits-piper-*-int8.tar.bz2` archives from the `k2-fsa/sherpa-onnx` `tts-models` GitHub release; extracted after checksum verification.
- Uzbek TTS: `uz_UZ-cv30fd02-medium.onnx` and its JSON config from `https://huggingface.co/rhasspy/piper-voices`.

Corrupted `.part` downloads that fail SHA-256 checks are automatically deleted and retried.

### Offline Voice & Memory Notes
- Voice input uses 16 kHz mono PCM16 recording. Recording auto-stops after about 1.6 seconds of silence once speech starts, and after 45 seconds maximum.
- `AppLanguage.code` (`en`, `ur`, `uz`, `ru`) is passed to Whisper as the language hint.
- Only one TTS model is kept in memory at a time. Switching target language frees the old TTS engine first.
- On low-RAM Android devices, the combined M2M100 + Whisper models need enough free memory; close other apps if loading fails.

### Standalone Native Bridge Scripts (Optional)
If you want to compile the C++ SentencePiece bridge outside Gradle or Flutter's Windows build:
- **Android (`arm64-v8a`, `armeabi-v7a`, `x86_64`):**
  ```bash
  ANDROID_NDK_HOME=$ANDROID_SDK_ROOT/ndk/28.2.13676358 ./native/sentencepiece_bridge/build_android.sh
  ```
- **Windows (`x64`):**
  ```powershell
  .\native\sentencepiece_bridge\build_windows.ps1
  ```

### 32-Bit (`armeabi-v7a`) vs. 64-Bit (`arm64-v8a`) Android Hardware Note
Both `armeabi-v7a` and `arm64-v8a` are enabled in `android/app/build.gradle.kts`, but note that a 418M-parameter M2M100 model (even INT8 quantized) consumes substantial memory during session initialization and decoding. Modern 64-bit `arm64-v8a` devices (4 GB+ RAM) handle it cleanly, whereas low-RAM 32-bit `armeabi-v7a` devices can hit per-process virtual memory limits.
