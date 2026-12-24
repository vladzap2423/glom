// Browser example. The caller supplies a scoped PingVela client and a DOM element.
// Call the returned function on navigation to release the object URL.
import { mediaBytes, mediaBase64 } from "@pingvela/sdk";

export async function showAttachment(client, message, file, container) {
  const visual = file.kind === "photo";
  if (!visual && !["audio", "voice"].includes(file.kind)) throw Error("Unsupported preview");
  const result = await client.download(message.key, message.id, file.index);
  const bytes = mediaBytes(result);
  const element = document.createElement(visual ? "img" : "audio");
  const name = document.createElement("strong");
  name.textContent = message.author;
  if (visual) element.alt = file.name;
  else element.controls = true;
  const url = URL.createObjectURL(new Blob([bytes], { type: file.mimeType || "" }));
  element.src = url;
  container.replaceChildren(name, element);
  return () => {
    if (!visual) element.pause();
    element.removeAttribute("src");
    URL.revokeObjectURL(url);
    name.remove();
    element.remove();
  };
}

export async function sendRecording(client, key, oggBlob, seconds) {
  const bytes = new Uint8Array(await oggBlob.arrayBuffer());
  return client.upload({ key, kind: "voice", duration: Math.ceil(seconds),
    name: "voice.ogg", base64: mediaBase64(bytes) });
}

// Call after the visible conversation has actually been rendered.
// Never mark an unseen message that arrived between the list and history requests.
export async function acknowledgeVisible(client, chat, newestVisibleMessage) {
  if (newestVisibleMessage?.key === chat.key && newestVisibleMessage.id === chat.lastId) {
    await client.markRead(chat.key, chat.lastId, true);
  }
}
