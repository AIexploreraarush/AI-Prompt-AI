
const input = document.getElementById("userInput");
const form = document.getElementById("chatForm");
const messages = document.getElementById("messages");
const welcome = document.getElementById("welcome");
const historyBox = document.getElementById("history");

let conversations = [];
let currentChat = [];

function displayMessage(text, sender) {
    welcome.style.display = "none";

    const message = document.createElement("div");
    message.className = "message";

    const icon = document.createElement("div");
    icon.className = "message-icon";
    icon.textContent = sender === "user" ? "👤" : "✦";

    const content = document.createElement("div");
    content.className = "message-content";
    content.textContent = text;

    message.append(icon, content);
    messages.appendChild(message);

    document.getElementById("chatArea").scrollTop =
        document.getElementById("chatArea").scrollHeight;
}

function saveHistory() {
    try {
        localStorage.setItem(
            "offlineAssistantHistory",
            JSON.stringify(conversations)
        );
    } catch (error) {
        console.warn("Could not save chat history.");
    }
}

function renderHistory() {
    historyBox.innerHTML = "";

    conversations.slice().reverse().forEach((chat, index) => {
        const item = document.createElement("div");
        item.className = "history-item";
        item.textContent = "💬 " + (chat.title || "New conversation");

        item.addEventListener("click", () => {
            openChat(conversations.length - 1 - index);
            closeSidebar();
        });

        historyBox.appendChild(item);
    });
}

function openChat(index) {
    currentChat = conversations[index].messages;
    messages.innerHTML = "";
    welcome.style.display = "none";

    currentChat.forEach(message => {
        displayMessage(message.text, message.sender);
    });
}

function newChat() {
    currentChat = [];
    messages.innerHTML = "";
    welcome.style.display = "block";
    input.focus();
}

async function askAI(question, conversation) {
    if (window.PromptAI && typeof window.PromptAI.ask === "function") {
        return await window.PromptAI.ask(conversation || question);
    }
    return "The built-in AI is available in the installed Android app.";
}

form.addEventListener("submit", async event => {
    event.preventDefault();

    const question = input.value.trim();
    if (!question) return;

    input.value = "";

    if (currentChat.length === 0) {
        conversations.push({
            title: question.slice(0, 35),
            messages: currentChat
        });
    }

    currentChat.push({
        text: question,
        sender: "user"
    });

    displayMessage(question, "user");

    const loading = document.createElement("div");
    loading.className = "message";
    loading.textContent = "✦ Prompt AI is thinking...";
    messages.appendChild(loading);

    try {
        const conversation = currentChat.slice(-12).map(message =>
            (message.sender === "user" ? "User: " : "Assistant: ") + message.text
        ).join("\n");
        const answer = await askAI(question, conversation);
        loading.remove();

        currentChat.push({
            text: answer,
            sender: "ai"
        });

        displayMessage(answer, "ai");
        saveHistory();
        renderHistory();

    } catch (error) {
        loading.remove();
        const detail = error && error.message ? error.message : "Unknown error";
        displayMessage("Prompt AI couldn't complete that reply. " + detail, "ai");
    }
});

document.getElementById("newChat").addEventListener("click", () => {
    newChat();
    closeSidebar();
});

const sidebar = document.getElementById("sidebar");
const sidebarBackdrop = document.getElementById("sidebarBackdrop");
const sidebarClose = document.getElementById("sidebarClose");
let sidebarBackStateActive = false;

function closeSidebar() {
    if (!sidebar.classList.contains("open")) return;
    sidebar.classList.remove("open");
    sidebarBackdrop.classList.remove("visible");
    document.body.classList.remove("sidebar-open");
    if (sidebarBackStateActive) {
        sidebarBackStateActive = false;
        // Remove the temporary history entry without navigating away from the chat.
        history.back();
    }
}

function openSidebar() {
    if (sidebar.classList.contains("open")) return;
    sidebar.classList.add("open");
    sidebarBackdrop.classList.add("visible");
    document.body.classList.add("sidebar-open");
    // Android's Back button produces popstate and closes the drawer first.
    history.pushState({ promptAiSidebar: true }, "");
    sidebarBackStateActive = true;
}

document.getElementById("menuButton").addEventListener("click", () => {
    sidebar.classList.contains("open") ? closeSidebar() : openSidebar();
});
sidebarClose.addEventListener("click", closeSidebar);
sidebarBackdrop.addEventListener("click", closeSidebar);
document.addEventListener("keydown", event => {
    if (event.key === "Escape") closeSidebar();
});
window.addEventListener("popstate", () => {
    if (sidebar.classList.contains("open")) {
        sidebarBackStateActive = false;
        sidebar.classList.remove("open");
        sidebarBackdrop.classList.remove("visible");
        document.body.classList.remove("sidebar-open");
    }
});

document.querySelectorAll("[data-prompt]").forEach(button => {
    button.addEventListener("click", () => {
        input.value = button.dataset.prompt;
        form.requestSubmit();
    });
});

document.getElementById("voiceButton").addEventListener("click", () => {
    const Recognition =
        window.SpeechRecognition || window.webkitSpeechRecognition;

    if (!Recognition) {
        alert("Voice input is not supported in this browser.");
        return;
    }

    const recognition = new Recognition();
    recognition.lang = "en-US";

    recognition.onresult = event => {
        input.value = event.results[0][0].transcript;
        input.focus();
    };

    recognition.onerror = () => {
        alert("Voice input could not start.");
    };

    recognition.start();
});

try {
    conversations = JSON.parse(
        localStorage.getItem("offlineAssistantHistory") || "[]"
    );

    if (!Array.isArray(conversations)) conversations = [];
} catch {
    conversations = [];
}

renderHistory();


// Keep the selected theme on this device.
(() => {
    const selector = document.getElementById("themeSelect");
    if (!selector) return;
    const themes = ["default", "dark", "light"];
    const apply = value => {
        const theme = themes.includes(value) ? value : "default";
        document.body.dataset.theme = theme;
        selector.value = theme;
        const meta = document.querySelector('meta[name="theme-color"]');
        if (meta) meta.content = theme === "dark" ? "#000000" : theme === "light" ? "#ffffff" : "#fff0f7";
    };
    const savedTheme = localStorage.getItem("promptAiTheme") || "default";
    apply(savedTheme);
    selector.addEventListener("change", () => {
        apply(selector.value);
        localStorage.setItem("promptAiTheme", selector.value);
    });
})();
