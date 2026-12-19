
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
            "promptAIHistory",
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

async function askAI(question) {
    /*
      REAL OFFLINE AI CONNECTION GOES HERE.

      The Android app must connect this function to its
      bundled AI model through a native Android bridge.

      No fake AI answers are generated here.
    */

    if (window.PromptAI && typeof window.PromptAI.ask === "function") {
        return await window.PromptAI.ask(question);
    }

    return "The AI engine is not connected yet. This website interface is ready, but the bundled offline Android AI engine still needs to be integrated.";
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
        const answer = await askAI(question);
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
        displayMessage("The AI engine encountered an error.", "ai");
    }
});

document.getElementById("newChat").addEventListener("click", newChat);

document.getElementById("menuButton").addEventListener("click", () => {
    document.getElementById("sidebar").classList.toggle("open");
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
        localStorage.getItem("promptAIHistory") || "[]"
    );

    if (!Array.isArray(conversations)) conversations = [];
} catch {
    conversations = [];
}

renderHistory();
