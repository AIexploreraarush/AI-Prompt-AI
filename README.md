# AAPAI

AAPAI is an Android AI assistant designed to run a language model locally on the phone. It does not use a cloud AI API.

## Offline model integration added

- Android app is built from the maintained `ggml-org/llama.cpp` Android example and its native inference library.
- The build script downloads the Qwen3 1.7B Q4_K_M GGUF model (about 1.28 GB) from its pinned Hugging Face revision and checks its SHA-256.
- The model is packaged inside the APK. On first launch, the app copies it into its private app storage and loads it through the native inference engine.
- The existing purple-and-black website interface is included as local WebView assets and calls the native model bridge.
- No online AI API is used for chat. The website opened in an ordinary browser remains an interface preview; offline model inference is available inside the Android app.

## Build

The GitHub Actions workflow is at `.github/workflows/build-android.yml`. It builds an installable debug APK and uploads it as the `AAPAI-Offline-AI-APK` workflow artifact.

The build has been configured, but the APK is **not yet verified**. A first CI attempt stopped during Android SDK setup before compiling the app. Do not treat an APK as ready until a later workflow run succeeds and the app is tested on a phone with internet disabled.

## Storage note

The model file alone is about 1.28 GB. The installed app also needs extra space while copying the model into private storage. The model is not downloaded separately after installation.
