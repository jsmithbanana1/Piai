const messagesEl = document.getElementById("messages");
const promptEl = document.getElementById("prompt");
const modelEl = document.getElementById("model");
let history = JSON.parse(localStorage.getItem("pi-ai-history") || "[]");

function render() {
  messagesEl.innerHTML = "";
  history.forEach(m => {
    const div = document.createElement("div");
    div.className = "message " + m.role;
    div.textContent = m.content;
    messagesEl.appendChild(div);
  });
  messagesEl.scrollTop = messagesEl.scrollHeight;
}
function save() {
  localStorage.setItem("pi-ai-history", JSON.stringify(history.slice(-40)));
}

async function refreshStatus() {
  try {
    const status = await (await fetch("/api/status")).json();
    document.getElementById("status").textContent =
      "Active: " + status.active_model + " — no internet required";
  } catch (_) {
    document.getElementById("status").textContent = "Local web service unreachable";
  }
  const data = await (await fetch("/api/models")).json();
  modelEl.innerHTML = "";
  data.models.forEach(m => {
    const o = document.createElement("option");
    o.value = m.id;
    o.textContent = m.name + (m.type === "vision" ? " (experimental)" : "");
    o.selected = m.id === data.active;
    modelEl.appendChild(o);
  });
}

modelEl.addEventListener("change", async () => {
  if (!confirm("Switching models stops and restarts the AI service. Continue?")) {
    refreshStatus();
    return;
  }
  document.getElementById("status").textContent = "Switching model...";
  const response = await fetch("/api/model/switch", {
    method: "POST",
    headers: {"Content-Type":"application/json"},
    body: JSON.stringify({id:modelEl.value})
  });
  const result = await response.json();
  if (!response.ok) alert(result.detail || result.error);
  await refreshStatus();
});

document.getElementById("clear").addEventListener("click", () => {
  history = [];
  save();
  render();
});

document.getElementById("chat").addEventListener("submit", async event => {
  event.preventDefault();
  const prompt = promptEl.value.trim();
  if (!prompt) return;
  promptEl.value = "";
  history.push({role:"user", content:prompt});
  history.push({role:"assistant", content:""});
  save();
  render();
  const reply = history[history.length - 1];
  try {
    const response = await fetch("/api/chat", {
      method:"POST",
      headers:{"Content-Type":"application/json"},
      body:JSON.stringify({messages:history.slice(0,-1)})
    });
    if (!response.ok) throw new Error((await response.json()).error || "Request failed");
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";
    while (true) {
      const {done,value} = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, {stream:true});
      const lines = buffer.split("\n");
      buffer = lines.pop();
      for (const line of lines) {
        if (!line.startsWith("data: ")) continue;
        const payload = line.slice(6).trim();
        if (payload === "[DONE]") continue;
        try {
          const data = JSON.parse(payload);
          const delta = data.choices?.[0]?.delta?.content;
          if (delta) {
            reply.content += delta;
            save();
            render();
          }
        } catch (_) {}
      }
    }
  } catch (error) {
    reply.content = "Error: " + error.message;
  }
  save();
  render();
});

document.getElementById("upload").addEventListener("click", async () => {
  const file = document.getElementById("docfile").files[0];
  if (!file) return alert("Choose a text file");
  if (file.size > 512*1024) return alert("File exceeds 512 KB");
  const text = await file.text();
  const response = await fetch("/api/doc/add", {
    method:"POST", headers:{"Content-Type":"application/json"},
    body:JSON.stringify({name:file.name, text})
  });
  if (!response.ok) alert((await response.json()).error);
  else alert("Indexed " + file.name);
});

document.getElementById("search").addEventListener("input", async event => {
  const q = event.target.value.trim();
  if (!q) return document.getElementById("search-results").textContent = "";
  const data = await (await fetch("/api/doc/search?q=" + encodeURIComponent(q))).json();
  document.getElementById("search-results").innerHTML = data.results.map(r =>
    "<p><strong>" + r.name.replace(/[<>]/g,"") + "</strong><br>" +
    r.snippet.replace(/[<>]/g,"") + "</p>"
  ).join("");
});

render();
refreshStatus();
