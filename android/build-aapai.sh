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
if [ "${PROMPT_AI_PLAY_BUNDLE:-0}" = "1" ]; then
  SOURCE_MODEL="$WORK/model.gguf"
  curl --fail --location --retry 5 --retry-all-errors "$MODEL_URL" --output "$SOURCE_MODEL"
  echo "$MODEL_SHA256  $SOURCE_MODEL" | sha256sum --check -
  for n in 0 1 2; do mkdir -p "$APP_DIR/model$((n+1))/src/main/assets"; done
  split -b 450m --numeric-suffixes=0 --suffix-length=1 "$SOURCE_MODEL" "$WORK/model.part."
  for n in 0 1 2; do
    test -s "$WORK/model.part.$n"
    cp "$WORK/model.part.$n" "$APP_DIR/model$((n+1))/src/main/assets/model.part.$n"
  done
  rm -f "$SOURCE_MODEL" "$WORK"/model.part.*
else
  curl --fail --location --retry 5 --retry-all-errors "$MODEL_URL" --output "$MODEL_FILE"
  echo "$MODEL_SHA256  $MODEL_FILE" | sha256sum --check -
fi

cat > "$APP_DIR/app/src/main/java/com/example/llama/MainActivity.kt" <<'KOTLIN'
package com.example.llama

import android.annotation.SuppressLint
import android.os.Bundle
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.util.Log
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.arm.aichat.AiChat
import com.arm.aichat.InferenceEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.jsoup.Jsoup
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.net.URLDecoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : AppCompatActivity() {
    companion object { private const val TAG = "PromptAI" }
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
        refreshOnlineData()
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
                val minimumModelBytes = 1_000_000_000L

                // Remove an incomplete earlier copy before installing the bundled model again.
                if (!model.isFile || model.length() < minimumModelBytes) {
                    updateStatus("Installing built-in AI model...")
                    model.delete()
                    val temporaryModel = File(models, "model.gguf.copying")
                    temporaryModel.delete()
                    assets.open("model.gguf").use { input ->
                        FileOutputStream(temporaryModel).use { output ->
                            input.copyTo(output, 1024 * 1024)
                            output.fd.sync()
                        }
                    }
                    if (!temporaryModel.isFile || temporaryModel.length() < minimumModelBytes) {
                        val copiedBytes = temporaryModel.length()
                        temporaryModel.delete()
                        throw IllegalStateException("Bundled model copy is incomplete ($copiedBytes bytes)")
                    }
                    if (!temporaryModel.renameTo(model)) {
                        temporaryModel.delete()
                        throw IllegalStateException("Could not move the copied model into place")
                    }
                }

                if (!model.isFile || !model.canRead() || model.length() < minimumModelBytes) {
                    throw IllegalStateException(
                        "Model file check failed: exists=${model.exists()}, readable=${model.canRead()}, bytes=${model.length()}"
                    )
                }

                updateStatus("Loading on-device AI...")
                Log.i(TAG, "Starting model load: path=${model.absolutePath}, bytes=${model.length()}")
                val localEngine = AiChat.getInferenceEngine(applicationContext)
                localEngine.loadModel(model.absolutePath)
                engine = localEngine
                ready = true
                updateStatus("AI ready • updating online data")
                Log.i(TAG, "On-device AI started successfully")
            } catch (error: Exception) {
                ready = false
                Log.e(TAG, "Prompt AI model startup failed", error)
                var root: Throwable = error
                while (root.cause != null && root.cause !== root) root = root.cause!!
                val detail = buildString {
                    append(error.javaClass.simpleName)
                    if (!error.message.isNullOrBlank()) append(": ").append(error.message)
                    if (root !== error) {
                        append(" | cause=").append(root.javaClass.simpleName)
                        if (!root.message.isNullOrBlank()) append(": ").append(root.message)
                    }
                }
                updateStatus("AI startup failed: $detail")
            }
        }
    }


    private fun httpGet(url: String): String {
        val connection = URL(url).openConnection() as HttpURLConnection
        connection.requestMethod = "GET"
        connection.connectTimeout = 10000
        connection.readTimeout = 15000
        connection.setRequestProperty("User-Agent", "PromptAI-Android/1.0 (personal assistant)")
        connection.setRequestProperty("Accept", "application/json")
        return try {
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            if (code !in 200..299) throw IllegalStateException("Online source returned HTTP $code")
            body
        } finally { connection.disconnect() }
    }

    private fun refreshOnlineData() {
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                val date = SimpleDateFormat("yyyy/MM/dd", Locale.US).format(Date())
                val json = JSONObject(httpGet("https://api.wikimedia.org/feed/v1/wikipedia/en/featured/$date"))
                val articles = json.optJSONObject("mostread")?.optJSONArray("articles")
                val items = StringBuilder("Recently featured Wikipedia information downloaded when the app opened:\n")
                if (articles != null) for (i in 0 until minOf(articles.length(), 6)) {
                    val item = articles.optJSONObject(i) ?: continue
                    val title = item.optString("title")
                    val extract = item.optString("extract")
                    val page = item.optJSONObject("content_urls")?.optJSONObject("desktop")?.optString("page", "")
                    if (title.isNotBlank() && extract.isNotBlank()) {
                        items.append("\n• ").append(title).append("\n").append(extract.take(900))
                            .append("\nSource: ").append(page).append("\n")
                    }
                }
                if (items.length > 90) {
                    getSharedPreferences("prompt_ai_online", MODE_PRIVATE).edit()
                        .putString("featured_context", items.toString())
                        .putLong("updated_at", System.currentTimeMillis()).apply()
                    updateStatus("AI ready • online data updated")
                } else updateStatus("AI ready • online search available")
            } catch (error: Exception) {
                Log.w(TAG, "Opening data refresh failed; saved data is kept", error)
                updateStatus("AI ready • offline or online refresh unavailable")
            }
        }
    }

    private fun searchOnline(query: String): String {
        val safeQuery = query.trim().take(180)
        if (safeQuery.isBlank()) return ""
        val encoded = URLEncoder.encode(safeQuery, "UTF-8")
        val result = StringBuilder("Live web search results from multiple public websites. Prefer recent, relevant facts and include source URLs. Results may be incomplete or unavailable.\n")

        // DuckDuckGo's public HTML results page does not require a user API key.
        // Fetch only a few relevant result pages; never crawl the whole internet.
        try {
            val searchUrl = "https://html.duckduckgo.com/html/?q=$encoded"
            val searchDoc = Jsoup.connect(searchUrl)
                .userAgent("Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36 PromptAI/1.0")
                .timeout(10000)
                .maxBodySize(1000000)
                .get()
            val links = searchDoc.select("a.result__a").take(4)
            var fetched = 0
            for (link in links) {
                if (fetched >= 3) break
                var pageUrl = link.absUrl("href")
                if (pageUrl.isBlank()) continue
                try {
                    val parsed = URL(pageUrl)
                    val redirect = parsed.query?.split("&")?.firstOrNull { it.startsWith("uddg=") }
                    if (parsed.host.contains("duckduckgo.com") && redirect != null) {
                        pageUrl = URLDecoder.decode(redirect.substringAfter("="), "UTF-8")
                    }
                    if (!pageUrl.startsWith("https://") && !pageUrl.startsWith("http://")) continue
                    val page = Jsoup.connect(pageUrl)
                        .userAgent("Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36 PromptAI/1.0")
                        .referrer("https://html.duckduckgo.com/")
                        .timeout(8000)
                        .maxBodySize(1200000)
                        .get()
                    page.select("script,style,nav,footer,header,aside,form,noscript,svg").remove()
                    val bodyText = page.body()?.text().orEmpty().take(2200)
                    if (bodyText.length < 100) continue
                    result.append("\nWebsite: ").append(link.text().take(180))
                        .append("\n").append(bodyText)
                        .append("\nSource: ").append(pageUrl).append("\n")
                    fetched++
                } catch (pageError: Exception) {
                    Log.w(TAG, "Could not read one web result", pageError)
                }
            }
        } catch (searchError: Exception) {
            Log.w(TAG, "General web search unavailable; trying Wikipedia", searchError)
        }

        // Keep Wikipedia as an additional source, not the only source.
        try {
            val wikiUrl = "https://en.wikipedia.org/w/api.php?action=query&generator=search&gsrsearch=$encoded&gsrlimit=2&prop=extracts&exintro=1&explaintext=1&format=json&utf8=1"
            val json = JSONObject(httpGet(wikiUrl))
            val pages = json.optJSONObject("query")?.optJSONObject("pages")
            if (pages != null) {
                val keys = pages.keys()
                var count = 0
                while (keys.hasNext() && count < 2) {
                    val page = pages.optJSONObject(keys.next()) ?: continue
                    val title = page.optString("title")
                    val extract = page.optString("extract")
                    if (title.isBlank() || extract.isBlank()) continue
                    result.append("\nWikipedia: ").append(title).append("\n").append(extract.take(1000))
                        .append("\nSource: https://en.wikipedia.org/wiki/")
                        .append(title.replace(" ", "_")).append("\n")
                    count++
                }
            }
        } catch (wikiError: Exception) {
            Log.w(TAG, "Wikipedia search unavailable", wikiError)
        }
        return if (result.length < 120) "" else result.toString().take(9000)
    }
    private fun cachedOnlineData(): String {
        val prefs = getSharedPreferences("prompt_ai_online", MODE_PRIVATE)
        return (prefs.getString("featured_context", "") ?: "") + "\n" +
            (prefs.getString("last_search_context", "") ?: "")
    }

    inner class NativePromptAI {
        @JavascriptInterface
        fun ask(question: String, requestId: String) {
            val localEngine = engine
            if (!ready || localEngine == null) {
                sendResult(requestId, "", modelStatus)
                return
            }
            lifecycleScope.launch(Dispatchers.IO) {
                try {
                    val latestQuestion = question.substringAfterLast("User:", question).trim()
                    val liveContext = try { searchOnline(latestQuestion) } catch (onlineError: Exception) {
                        Log.w(TAG, "Live search unavailable; using saved online data", onlineError)
                        ""
                    }
                    if (liveContext.isNotBlank()) {
                        getSharedPreferences("prompt_ai_online", MODE_PRIVATE).edit()
                            .putString("last_search_context", liveContext).apply()
                    }
                    val recentContext = liveContext.ifBlank { cachedOnlineData() }
                    val answer = StringBuilder()
                    // Qwen3 supports /no_think for direct answers without visible reasoning.
                    // Concise replies also reduce the number of tokens generated.
                    val prompt = "You are Prompt AI, a helpful and honest assistant. " +
                        "Answer the latest user message using the conversation history below and the online reference material when relevant. " +
                        "Online results may come from public websites and Wikipedia; sources can be incomplete, blocked, or out of date. Prefer recent sources, compare information when possible, and never pretend the search covers the entire internet. " +
                        "Use the supplied source URLs for claims based on online material. " +
                        "If the material is missing, outdated, or insufficient, say so instead of inventing facts. " +
                        "When offline, use saved reference material if available and your built-in knowledge; be honest when current facts cannot be checked. " +
                        "Give enough detail to answer properly. For multi-part questions, answer every part. " +
                        "Use numbered steps or bullets when useful. For coding, provide working code and a brief explanation. " +
                        "Do not claim to know everything. Do not reveal hidden reasoning.\n\n" +
                        "Online reference material:\n" + recentContext.take(7500) +
                        "\n\nConversation:\n" + question.trim() + "\nAssistant: /no_think"
                    withTimeout(180_000) {
                        localEngine.sendUserPrompt(prompt).collect { token -> answer.append(token) }
                    }
                    if (answer.isEmpty()) throw IllegalStateException("The model returned an empty answer. Please try again.")
                    sendResult(requestId, answer.toString().trim(), null)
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
s = p.read_text().replace('applicationId = "com.example.llama.aichat"', 'applicationId = "com.aapai.promptai2"')
s = s.replace('versionName = "1.0"', 'versionName = "1.0.2"')
if 'implementation("org.jsoup:jsoup:1.18.3")' not in s:
    s = s.replace('dependencies {', 'dependencies {\n    implementation("org.jsoup:jsoup:1.18.3")', 1)
p.write_text(s)
p = Path(os.environ["PROMPT_AI_APP_DIR"]) / "app/src/main/res/values/strings.xml"
if p.exists():
    s = p.read_text().replace("AiChat", "Prompt AI").replace("AI Chat", "Prompt AI")
    p.write_text(s)
proguard = Path(os.environ["PROMPT_AI_APP_DIR"]) / "app/proguard-rules.pro"
with proguard.open("a") as f:
    f.write("\n# Preserve the native chat bridge called from WebView JavaScript.\n")
    f.write("-keep class com.example.llama.MainActivity$NativePromptAI { *; }\n")
PY


'
from pathlib import Path
import os
app = Path(os.environ["PROMPT_AI_APP_DIR"])
p = app / "lib/build.gradle.kts"
s = p.read_text()
s = s.replace('abiFilters += listOf("arm64-v8a", "x86_64")',
              'abiFilters += listOf("arm64-v8a")')
s = s.replace('-DGGML_CPU_ALL_VARIANTS=ON', '-DGGML_CPU_ALL_VARIANTS=OFF')
p.write_text(s, encoding="utf-8")
PYABI


# Play-only AAB packaging: install-time dynamic feature modules for the full model.
if [ "${PROMPT_AI_PLAY_BUNDLE:-0}" = "1" ]; then
  # The app is intended for modern Android phones. Keep only the ARM64 native
  # libraries in the base module, and avoid bundling every CPU-specific variant.
  # This substantially reduces the base module while retaining the full model.
  python3 - <<'PYABI
  python3 - <<'PY'
from pathlib import Path
import os
app = Path(os.environ["PROMPT_AI_APP_DIR"])
# Correct package identity for the existing Play Console listing.
p = app / "app/build.gradle.kts"
s = p.read_text().replace('applicationId = "com.aapai.promptai2"', 'applicationId = "com.prompt_ai.app"')
s = s.replace('android {', 'android {\n    dynamicFeatures += setOf(":model1", ":model2", ":model3")', 1)
s = s.replace('    buildTypes {', '''    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("PROMPT_AI_KEYSTORE_PATH") ?: "upload-key.p12")
            storePassword = System.getenv("KEYSTORE_PASSWORD")
            keyAlias = "promptai-upload"
            keyPassword = System.getenv("KEYSTORE_PASSWORD")
        }
    }
    buildTypes {''', 1)
s = s.replace('        release {\n', '        release {\n            signingConfig = signingConfigs.getByName("release")\n', 1)
p.write_text(s)

settings = app / "settings.gradle.kts"
s = settings.read_text()
for name in ("model1", "model2", "model3"):
    line = f'include(":{name}")'
    if line not in s: s += "\n" + line
settings.write_text(s)

catalog = app / "gradle/libs.versions.toml"
s = catalog.read_text()
if "android-dynamic-feature" not in s:
    s = s.replace('android-application = { id = "com.android.application", version.ref = "agp" }',
                  'android-application = { id = "com.android.application", version.ref = "agp" }\nandroid-dynamic-feature = { id = "com.android.dynamic-feature", version.ref = "agp" }')
catalog.write_text(s)

# The model is assembled from three install-time feature-module assets.
kotlin = app / "app/src/main/java/com/example/llama/MainActivity.kt"
ks = kotlin.read_text()
old = """                    assets.open("model.gguf").use { input ->
                        FileOutputStream(temporaryModel).use { output ->
                            input.copyTo(output, 1024 * 1024)
                            output.fd.sync()
                        }
                    }"""
new = """                    FileOutputStream(temporaryModel).use { output ->
                        for (part in 0..2) {
                            applicationContext.assets.open("model.part.$part").use { input ->
                                input.copyTo(output, 1024 * 1024)
                            }
                        }
                        output.fd.sync()
                    }"""
if old not in ks:
    raise SystemExit("Could not locate the model-copy code for Play bundle conversion")
kotlin.write_text(ks.replace(old, new), encoding="utf-8")

for name in ("model1", "model2", "model3"):
    module = app / name
    (module / "src/main").mkdir(parents=True, exist_ok=True)
    (module / "build.gradle.kts").write_text('''plugins {
    id("com.android.dynamic-feature")
}
android {
    namespace = "com.example.llama.MODELNAME"
    compileSdk = 36
    defaultConfig { minSdk = 33 }
}
dependencies { implementation(project(":app")) }
'''.replace("MODELNAME", name), encoding="utf-8")
    (module / "src/main/AndroidManifest.xml").write_text('''<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:dist="http://schemas.android.com/apk/distribution">
    <dist:module dist:title="@string/app_name">
        <dist:delivery><dist:install-time /></dist:delivery>
        <dist:fusing dist:include="true" />
    </dist:module>
    <application android:hasCode="false" />
</manifest>
''', encoding="utf-8")
PY
fi

# Give the installed app its own Prompt AI identity: launcher icon, round icon,
# Android 12+ splash artwork, and display name (never the upstream sample name).
python3 - <<'PY'
from pathlib import Path
import os
app = Path(os.environ["PROMPT_AI_APP_DIR"])
res = app / "app/src/main/res"
(res / "drawable").mkdir(parents=True, exist_ok=True)
(res / "mipmap-anydpi-v26").mkdir(parents=True, exist_ok=True)
(res / "values").mkdir(parents=True, exist_ok=True)

(res / "drawable/ic_prompt_ai.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp"
    android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#080B35" android:pathData="M0,0h108v108h-108z"/>
    <path android:fillColor="#2635C9" android:pathData="M54,12a42,42 0,1 0,0 84a42,42 0,1 0,0 -84"/>
    <path android:fillColor="#10164F" android:pathData="M29,34c0,-7 6,-13 13,-13h27c7,0 13,6 13,13v25c0,7 -6,13 -13,13H49L34,86v-14c-3,-2 -5,-7 -5,-13z"/>
    <path android:fillColor="#45E8FF" android:pathData="M28,43c0,-8 6,-14 14,-14h24c8,0 14,6 14,14v17c0,8 -6,14 -14,14H49L35,85v-13c-4,-2 -7,-7 -7,-12z"/>
    <path android:fillColor="#2925A8" android:pathData="M37,43c0,-5 4,-9 9,-9h18c5,0 9,4 9,9v14c0,5 -4,9 -9,9H49l-9,8v-9c-2,-2 -3,-5 -3,-8z"/>
    <path android:fillColor="#FFFFFF" android:pathData="M54,35l5.5,12.5L72,53l-12.5,5.5L54,71l-5.5,-12.5L36,53l12.5,-5.5z"/>
    <path android:fillColor="#E879FF" android:pathData="M22,78c12,13 43,18 65,-2c5,-5 8,-10 10,-16c-1,15 -10,28 -24,34c-20,9 -43,3 -51,-16z"/>
</vector>
""", encoding="utf-8")

adaptive = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/prompt_ai_icon_background"/>
    <foreground android:drawable="@drawable/ic_prompt_ai"/>
</adaptive-icon>
"""
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(adaptive, encoding="utf-8")
(res / "mipmap-anydpi-v26/ic_launcher_round.xml").write_text(adaptive, encoding="utf-8")
(res / "values/prompt_ai_colors.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="prompt_ai_icon_background">#080B35</color>
    <color name="prompt_ai_splash_background">#080B35</color>
</resources>
""", encoding="utf-8")

strings = res / "values/strings.xml"
strings.write_text("""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">Prompt AI</string>
</resources>
""", encoding="utf-8")

manifest = app / "app/src/main/AndroidManifest.xml"
m = manifest.read_text(encoding="utf-8")
if 'android.permission.INTERNET' not in m:
    m = m.replace('<manifest ', '<manifest ')
    m = m.replace('    <application', '    <uses-permission android:name="android.permission.INTERNET" />\n    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />\n    <application', 1)
m = m.replace('android:icon="@mipmap/ic_launcher_round"', 'android:icon="@mipmap/ic_launcher"')
m = m.replace('android:roundIcon="@mipmap/ic_launcher_round"', 'android:roundIcon="@mipmap/ic_launcher_round"')
manifest.write_text(m, encoding="utf-8")

# Brand the Android 12+ launch screen with the same Prompt AI mark.
(res / "values/themes.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="Base.Theme.AiChatSample" parent="Theme.Material3.DayNight.NoActionBar">
        <item name="android:windowSplashScreenBackground">@color/prompt_ai_splash_background</item>
        <item name="android:windowSplashScreenAnimatedIcon">@drawable/ic_prompt_ai</item>
        <item name="android:windowSplashScreenIconBackgroundColor">@color/prompt_ai_icon_background</item>
        <item name="android:windowLightStatusBar">false</item>
        <item name="android:navigationBarColor">#080B35</item>
    </style>
    <style name="Theme.AiChatSample" parent="Base.Theme.AiChatSample" />
</resources>
""", encoding="utf-8")
PY

cd "$APP_DIR"
chmod +x gradlew
if [ "${PROMPT_AI_PLAY_BUNDLE:-0}" = "1" ]; then
  ./gradlew --no-daemon --stacktrace bundleRelease
  mkdir -p "$ROOT/build-output"
  cp app/build/outputs/bundle/release/app-release.aab "$ROOT/build-output/Prompt-AI.aab"
  echo "AAB created: $ROOT/build-output/Prompt-AI.aab"
  exit 0
fi
./gradlew --no-daemon --stacktrace assembleDebug
mkdir -p "$ROOT/build-output"
cp app/build/outputs/apk/debug/app-debug.apk "$ROOT/build-output/Prompt-AI.apk"
echo "APK created: $ROOT/build-output/Prompt-AI.apk"

# Rebuild request: regenerate the complete standalone Prompt AI APK from the pinned full model and current app sources.
# Build identity 1.0.2 uses a fresh package ID to avoid conflicts with older temporary debug signatures.
