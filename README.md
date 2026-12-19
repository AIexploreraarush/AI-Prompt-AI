# Prompt AI

Prompt AI is a local-first Android assistant that is designed to run its language model on the device.

**Owner:** Aarush P

## Current implementation

- The Android build is based on the maintained `ggml-org/llama.cpp` Android example and its native inference library.
- The build script downloads a pinned Qwen3 1.7B Q4_K_M GGUF model (about 1.28 GB) and verifies its SHA-256 checksum.
- The model is intended to be packaged inside the APK and copied into private app storage on first launch.
- The interface is bundled as local WebView assets and is intended to communicate with the on-device inference engine.
- Chat is designed not to call a cloud AI API.

## Build and verification

The Android build workflow is stored under `.github/workflows/`. A successful APK build and a real-device test with Wi-Fi and mobile data disabled are still required before Prompt AI can be described as working fully offline.

**Status:** The APK and on-device inference have not yet been verified. Do not distribute this as a finished product until the build succeeds and offline testing passes.

## Storage

The model file is about 1.28 GB. The phone also needs extra free space while the model is copied into the app's private storage.
