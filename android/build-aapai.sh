#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${RUNNER_TEMP:-/tmp}/prompt-ai-android-build"
LLAMA_DIR="$WORK/llama.cpp"
APP_DIR="$WORK/project"
MODEL_DIR="$APP_DIR/app/src/main/assets"
MODEL_FILE="$MODEL_DIR/model.gguf"
MODEL_URL="https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/daeb8e2d528a760970442092f6bf1e55c3b659eb/Qwen3-1.7B-Q4_K_M.gguf"
MODEL_SHA256="d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"

rm -rf "$WORK"
mkdir -p "$WORK"
git clone --depth 1 https://github.com/ggml-org/llama.cpp.git "$LLAMA_DIR"
cp -a "$LLAMA_DIR/examples/llama.android" "$APP_DIR"
mkdir -p "$MODEL_DIR" "$APP_DIR/app/src/main/assets/www"
cp "$ROOT/index.html" "$ROOT/style.css" "$ROOT/script.js" "$APP_DIR/app/src/main/assets/www/"

echo "Downloading pinned Qwen3 1.7B Q4_K_M model (about 1.28 GB)..."
curl --fail --location --retry 5 --retry-all-errors "$MODEL_URL" --output "$MODEL_FILE"
echo "$MODEL_SHA256  $MODEL_FILE" | sha256sum --check -

cat > "$APP_DIR/app/src/main/java/com/example/llama/MainActivity.kt" <<'KOTLIN'
package com.example.llama

import android.annotation.SuppressLint
import android.os.Bundle
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.arm.aichat.AiChat
import com.arm.aichat.InferenceEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

class MainActivity : AppCompatActivity() {
    private lateinit var webView: WebView
    @Volatile private var engine: InferenceEngine? = null
    @Volatile private var modelStatus = "Preparing the built-in AI model..."
    @Volatile private var ready = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        webView = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webChromeClient = WebChromeClient()
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) {
                    installBridge()
                }
            }
            addJavascriptInterface(NativePromptAI(), "NativePromptAI")
        }
        setContentView(webView)
        webView.loadUrl("file:///android_asset/www/index.html")
        prepareModel()
    }

    private fun installBridge() {
        val js = """
            window.PromptAI = {
              ask: function(question) {
                return new Promise(function(resolve, reject) {
                  const id = String(Date.now()) + Math.random().toString(16).slice(2);
                  window.__aapaiPending = window.__aapaiPending || {};
                  window.__aapaiPending[id] = {resolve: resolve, reject: reject};
                  NativePromptAI.ask(String(question), id);
                });
              }
            };
            window.__aapaiResult = function(id, answer, error) {
              const pending = window.__aapaiPending && window.__aapaiPending[id];
              if (!pending) return;
              delete window.__aapaiPending[id];
              if (error) pending.reject(new Error(error));
              else pending.resolve(answer);
            };
            const status = document.querySelector('.connection span:last-child');
            if (status) status.textContent = ${JSONObject.quote(modelStatus)};
        """.trimIndent()
        webView.evaluateJavascript(js, null)
    }

    private fun updateStatus(message: String) {
        modelStatus = message
        if (::webView.isInitialized) runOnUiThread {
            webView.evaluateJavascript(
                "const s=document.querySelector('.connection span:last-child'); if(s) s.textContent=${JSONObject.quote(message)};",
                null
            )
        }
    }

    private fun prepareModel() {
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                val models = File(filesDir, "models").apply { mkdirs() }
                val model = File(models, "Qwen3-1.7B-Q4_K_M.gguf")
                if (!model.exists() || model.length() < 1_000_000_000L) {
                    updateStatus("Installing built-in AI model...")
                    assets.open("model.gguf").use { input ->
                        FileOutputStream(model).use { output -> input.copyTo(output, 1024 * 1024) }
                    }
                }
                updateStatus("Loading on-device AI...")
                val localEngine = AiChat.getInferenceEngine(applicationContext)
                localEngine.loadModel(model.absolutePath)
                engine = localEngine
                ready = true
                updateStatus("On-device AI ready • Offline")
            } catch (error: Exception) {
                ready = false
                updateStatus("AI startup failed: " + (error.message ?: "unknown error"))
            }
        }
    }

    inner class NativePromptAI {
        @JavascriptInterface
        fun ask(question: String, requestId: String) {
            val localEngine = engine
            if (!ready || localEngine == null) {
                sendResult(requestId, "", modelStatus)
                return
            }
            lifecycleScope.launch(Dispatchers.Default) {
                try {
                    val answer = StringBuilder()
                    localEngine.sendUserPrompt(question).collect { token -> answer.append(token) }
                    sendResult(requestId, answer.toString(), null)
                } catch (error: Exception) {
                    sendResult(requestId, "", error.message ?: "The local model could not answer.")
                }
            }
        }
    }

    private fun sendResult(id: String, answer: String, error: String?) {
        val js = "window.__aapaiResult && window.__aapaiResult(" +
            JSONObject.quote(id) + "," + JSONObject.quote(answer) + "," +
            (error?.let { JSONObject.quote(it) } ?: "null") + ");"
        runOnUiThread { webView.evaluateJavascript(js, null) }
    }

    override fun onDestroy() {
        engine?.destroy()
        engine = null
        super.onDestroy()
    }
}
KOTLIN

export PROMPT_AI_LLAMA_DIR="$LLAMA_DIR"
export PROMPT_AI_APP_DIR="$APP_DIR"
python3 - <<'PY'
from pathlib import Path
import os
cmake = Path(os.environ["PROMPT_AI_APP_DIR"]) / "lib/src/main/cpp/CMakeLists.txt"
cmake_text = cmake.read_text()
cmake_text = cmake_text.replace(
    "set(LLAMA_SRC ${CMAKE_CURRENT_LIST_DIR}/../../../../../../)",
    'set(LLAMA_SRC "' + os.environ["PROMPT_AI_LLAMA_DIR"] + '")'
)
cmake.write_text(cmake_text)
p = Path(os.environ["PROMPT_AI_APP_DIR"]) / "app/build.gradle.kts"
s = p.read_text().replace('applicationId = "com.example.llama.aichat"', 'applicationId = "com.aapai.offline"')
s = s.replace('versionName = "1.0"', 'versionName = "1.0.0"')
p.write_text(s)
p = Path(os.environ["PROMPT_AI_APP_DIR"]) / "app/src/main/res/values/strings.xml"
if p.exists():
    s = p.read_text().replace("AiChat", "Prompt AI").replace("AI Chat", "Prompt AI")
    p.write_text(s)
proguard = Path(os.environ["PROMPT_AI_APP_DIR"]) / "app/proguard-rules.pro"
with proguard.open("a") as f:
    f.write("\\n# Preserve the native chat bridge called from WebView JavaScript.\\n")
    f.write("-keep class com.example.llama.MainActivity$NativePromptAI { *; }\\n")
PY

cd "$APP_DIR"
chmod +x gradlew
./gradlew --no-daemon --stacktrace assembleDebug
mkdir -p "$ROOT/build-output"
cp app/build/outputs/apk/debug/app-debug.apk "$ROOT/build-output/Prompt-AI.apk"
echo "APK created: $ROOT/build-output/Prompt-AI.apk"
