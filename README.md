# AAPAI

AAPAI is intended to be an Android AI assistant with a purple-and-black web interface and a genuinely on-device language model.

## Current status

- The repository currently contains the web interface files: `index.html`, `style.css`, and `script.js`.
- The current chat interface is not yet connected to a real offline language model.
- A working offline Android build still requires a native Android app, an on-device inference runtime, and a compatible model.

## Planned Android architecture

- Android app using Kotlin and a local WebView interface.
- A native bridge between the chat interface and the on-device inference engine.
- A quantized model packaged with the app and copied into app-private storage on first launch.
- A GitHub Actions workflow to build and publish the APK.

## Important

The web interface alone cannot run a large language model offline. The APK must include both the inference runtime and a compatible model. No APK is claimed to be available until a successful build has been produced and tested offline.
