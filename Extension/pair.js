const statusLine = document.querySelector('[role="status"]');
const field = document.querySelector("input");
document.querySelector("form").onsubmit = async event => {
  event.preventDefault();
  try {
    const response = await fetch("http://127.0.0.1:43827/pair", {
      method: "POST", headers: { "X-Pair-Code": field.value }, body: "",
      signal: AbortSignal.timeout(3000)
    });
    const token = await response.text();
    if (!response.ok || !/^[a-f0-9]{64}$/.test(token)) throw Error();
    await chrome.storage.local.set({ bridgeToken: token });
    field.value = "";
    statusLine.textContent = "Paired. Open YouTube Music.";
  } catch {
    statusLine.textContent = "Open Miniplayer and request a fresh code.";
  }
};
