const picker = document.querySelector("details#download-picker");
const summary = picker?.querySelector(":scope > summary");

if (picker && summary) {
  function closeFromOutside(event) {
    if (picker.open && !event.composedPath().includes(picker)) picker.open = false;
  }

  document.addEventListener("click", closeFromOutside);
  document.addEventListener("focusin", closeFromOutside);
  window.addEventListener("blur", () => { picker.open = false; });

  picker.addEventListener("click", (event) => {
    if (event.target instanceof Element && event.target.closest('a[href^="#"]')) {
      picker.open = false;
    }
  });

  document.addEventListener("keydown", (event) => {
    if (event.key !== "Escape" || !picker.open) return;
    event.preventDefault();
    picker.open = false;
    summary.focus();
  });
}

async function showLocalDownloads() {
  const links = [...document.querySelectorAll("[data-release-file]")];
  const available = await Promise.all(links.map(async (link) => {
    const url = new URL(`downloads/${encodeURIComponent(link.dataset.releaseFile)}`, document.baseURI);
    try {
      const response = await fetch(url, { method: "HEAD" });
      if (!response.ok || !response.headers.get("content-disposition")?.startsWith("attachment;")) return false;
    } catch {
      return false;
    }
    link.href = url.href;
    link.hidden = false;
    return link.dataset.releaseFile !== "SHA256SUMS.txt";
  }));
  if (available.some(Boolean)) document.getElementById("download-status").textContent = "本地测试包";
}

if (["127.0.0.1", "localhost"].includes(location.hostname)) showLocalDownloads();
