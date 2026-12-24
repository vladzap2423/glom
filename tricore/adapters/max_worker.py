"""Private JSON lines pipe. No network listener or MCP tools."""

import asyncio, json, sys, logging, time
from pathlib import Path
import base64
import math
import mimetypes
import re
from urllib.parse import urlparse
import aiohttp

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "vendor" / "pymax"))
from pymax import __version__, ExtraConfig, WebClient, Photo, File, Video, Voice

if __version__ != "2.5.0":
    sys.exit(2)
from pymax.auth.qr import QrAuthFlow
from pymax.session.models import SessionInfo
from pymax.types.domain.attachments.sticker import StickerAttachment
from pymax.types.domain.login import LoginResponse, Chat, Message


logging.disable(logging.CRITICAL)
pipe = sys.stdout
sys.stdout = sys.stderr


def emit(**data):
    print(json.dumps(data), file=pipe, flush=True)


async def receive():
    line = await asyncio.to_thread(sys.stdin.readline)
    if not line:
        raise EOFError
    return json.loads(line)


class Vault:
    def __init__(self, value):
        self.info = SessionInfo.model_validate_json(value) if value else None

    async def save_session(self, session_info):
        self.info = session_info
        emit(vault=session_info.model_dump_json())

    async def load_session(self):
        return self.info

    async def load_session_by_device_id(self, device_id):
        return self.info if self.info and self.info.device_id == device_id else None

    async def load_session_by_phone(self, phone):
        return self.info if self.info and self.info.phone == phone else None

    async def update_token(self, old_token, new_token):
        if self.info and self.info.token == old_token:
            self.info.token = new_token
            await self.save_session(self.info)

    async def delete_session(self, token):
        self.info = None
        emit(vault=None)

    async def close(self):
        pass


class Login:
    async def show_qr(self, qr_url):
        emit(qr=qr_url)

    async def get_password(self, hint=None):
        emit(password=True)
        return (await receive())["password"]


def attachment_kind(a):
    value = getattr(a, "type", None)
    value = getattr(value, "value", value)
    if value == "FILE" and (attachment_mime(a) or "").startswith("audio/"):
        return "audio"
    return {
        "PHOTO": "photo", "STICKER": "sticker", "FILE": "document",
        "AUDIO": "voice", "VIDEO": "video",
    }.get(value)


def attachment_mime(attachment, kind=None):
    value = getattr(attachment, "mime_type", None)
    if isinstance(value, str) and re.fullmatch(r"[a-z0-9.+-]+/[a-z0-9.+-]+", value.lower()):
        return value.lower()
    name = getattr(attachment, "name", None)
    if name:
        return mimetypes.guess_type(name)[0]
    if kind == "voice":
        return "audio/ogg"
    return None


def safe_link(value):
    if not isinstance(value, str) or len(value) > 2048:
        return None
    try:
        u = urlparse(value)
        if u.scheme in ("https", "http") and u.hostname and not u.username and not u.password:
            return value
    except ValueError:
        pass
    return None


def message_content(m, cards=None):
    files, links = [], []
    def collect(message, nested=False):
        for i, a in enumerate(getattr(message, "attaches", None) or []):
            kind = attachment_kind(a)
            if kind:
                duration = getattr(a, "duration", None)
                if kind == "voice" and duration is not None:
                    duration /= 1000  # PyMax voice attachments use milliseconds.
                item = dict(kind=kind, index=-1-i if nested else i,
                    name=getattr(a, "name", None), size=getattr(a, "size", None),
                    duration=duration)
                mime = attachment_mime(a, kind)
                if mime:
                    item["mimeType"] = mime
                files.append(item)
            elif getattr(getattr(a, "type", None), "value", getattr(a, "type", None)) == "SHARE":
                url = safe_link(getattr(a, "url", None))
                if url:
                    links.append(url)
                    if cards is not None and not cards:
                        cards.append(dict(url=url, title=(getattr(a, "title", None) or "")[:180],
                            description=(getattr(a, "description", None) or "")[:320]))
        for element in getattr(message, "elements", None) or []:
            url = safe_link(getattr(getattr(element, "attributes", None), "url", None))
            if url:
                links.append(url)

    collect(m)
    link = getattr(m, "link", None)
    forward = None
    text = getattr(m, "text", "") or ""
    if type(link).__name__ == "ForwardLink" and getattr(link, "message", None):
        original = link.message
        forward = {"author": str(getattr(link, "chat_name", None) or
            getattr(original, "sender", None) or "Неизвестный источник")[:160]}
        original_text = getattr(original, "text", "") or ""
        if original_text and original_text != text:
            text = (text + "\n" + original_text).strip()
        collect(original, nested=True)
    for url in dict.fromkeys(links):
        if url not in text:
            text = (text + "\n" + url).strip()
    return text, files[:20], forward


# Per-process cache. A new MAX login always starts a fresh worker.
_sender_names = {}


async def resolve_names(client, ids):
    ids = list(dict.fromkeys(i for i in ids if isinstance(i, int) and i > 0 and i not in _sender_names))
    for i in range(0, len(ids), 50):
        try:
            users = await asyncio.wait_for(client.get_users(ids[i:i+50]), timeout=3)
            for user in users:
                for name in user.names or []:
                    label = name.name or " ".join(
                        str(part) for part in (name.first_name, getattr(name, "last_name", None)) if part
                    )
                    if label:
                        _sender_names[user.id] = label
                        break
        except Exception:
            # Missing contact data must not delay messages indefinitely.
            continue


async def resolve_authors(client, items, account):
    await resolve_names(client, (m.sender for m in items if str(m.sender) != account))


def peer_id(chat, account):
    return next((p for p in (getattr(chat, "participants", None) or []) if str(p) != account), None)


def publish_chat(chat, account):
    cid = str(chat.id)
    kind = getattr(chat, "type", None)
    direct = getattr(kind, "value", kind) == "DIALOG"
    title = chat.title or _sender_names.get(peer_id(chat, account)) or cid
    emit(chat=cid, title=title, unread=chat.new_messages, direct=direct)


async def publish_incoming(client, message, account, known_chats):
    if message.chat_id is None:
        return
    chat_id = message.chat_id
    chat = None
    if chat_id not in known_chats:
        try:
            chat = await asyncio.wait_for(client.get_chat(chat_id), timeout=3)
        except Exception:
            pass
    ids = [] if str(message.sender) == account else [message.sender]
    if chat and not chat.title:
        ids.append(peer_id(chat, account))
    await resolve_names(client, ids)
    if chat and chat_id not in known_chats:
        publish_chat(chat, account)
        known_chats.add(chat_id)
    publish(message, str(chat_id), account, live=True)

def publish(m, cid, account, live=False):
    cards = []
    body, files, forward = message_content(m, cards)
    reactions = (
        [dict(emoji=x.reaction, count=x.count) for x in (m.reaction_info.counters or [])]
        if m.reaction_info else []
    )
    reply = (str(m.link.message.id)
        if type(m.link).__name__ == "ReplyLink" and str(m.link.chat_id) == cid
        else None)
    meta = dict(files=files, reactions=reactions, reply=reply)
    if cards:
        meta["card"] = cards[0]
    if forward:
        meta["forward"] = forward
    emit(chatId=cid, mid=str(m.id), time=m.time,
        author="Вы" if str(m.sender) == account else _sender_names.get(m.sender, str(m.sender or "Участник")),
        body=body, meta=meta, live=live)


def selected_attachment(message, index):
    if not isinstance(index, int) or isinstance(index, bool):
        raise ValueError()
    if index < 0:
        link = getattr(message, "link", None)
        if type(link).__name__ != "ForwardLink" or not getattr(link, "message", None):
            raise ValueError()
        message, index = link.message, -1-index
    if index >= len(message.attaches):
        raise ValueError()
    return message.attaches[index], message


async def fetch_asset(url):
    parsed = urlparse(url or "")
    host = parsed.hostname or ""
    if (
        parsed.scheme != "https"
        or parsed.username
        or parsed.password
        or parsed.port not in (None, 443)
        or not any(
            host.endswith("." + name)
            for name in (
                "max.ru",
                "okcdn.ru",
                "mycdn.me",
                "userapi.com",
                "vkuserphoto.ru",
                "vkuseraudio.net",
                "vkuser.net",
                "vk-cdn.net",
            )
        )
    ):
        raise ValueError("Unsupported media origin")
    async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=40)) as http:
        async with http.get(url, allow_redirects=False) as response:
            if response.status != 200:
                raise ValueError("Unavailable media")
            data = bytearray()
            async for part in response.content.iter_chunked(65536):
                if len(data) + len(part) > 24 * 1024 * 1024:
                    raise ValueError("Size limit")
                data.extend(part)
            return base64.b64encode(data).decode("ascii")


def upload_attachment(path, kind=None, duration=None):
    if kind in ("sticker", "animation"):
        raise ValueError("MAX does not support this upload kind")
    if kind == "voice":
        if (isinstance(duration, bool) or not isinstance(duration, (int, float))
                or not math.isfinite(duration) or not 0.001 <= duration <= 2147483.647):
            raise ValueError("Voice duration must be in seconds")
        with path.open("rb") as stream:
            header = stream.read(290)
        if len(header) < 27 or not header.startswith(b"OggS") or not header.startswith(b"OpusHead", 27 + header[26]):
            raise ValueError("Voice requires OGG/Opus")
        return Voice(path=str(path), duration=round(duration * 1000))
    if kind == "photo" or (kind is None and path.suffix.lower() in (".png", ".jpg", ".jpeg")):
        return Photo(path=str(path))
    if kind == "video":
        return Video(path=str(path))
    if kind in (None, "audio", "document"):
        # PyMax has no music attachment uploader. Send the original audio as a file.
        return File(path=str(path))
    raise ValueError("Unsupported upload kind")


async def action(client, account, req):
    cid = int(req["chat"])
    mid = int(req.get("id") or 0)
    op = req["op"]
    if op == "markRead":
        if mid <= 0:
            raise ValueError()
        await client.api.messages.read_message(mid, cid)
    elif op == "react":
        await client.add_reaction(cid, mid, req["emoji"])
    elif op == "upload":
        path = Path(req["file"])
        if not path.is_file() or path.stat().st_size > 24 * 1024 * 1024:
            raise ValueError()
        attachment = upload_attachment(path, req.get("kind"), req.get("duration"))
        m = await client.send_message(
            cid,
            req.get("caption") or None,
            reply_to=mid or None,
            attachments=[attachment],
        )
        if not m or not m.id:
            raise ValueError("Upload not confirmed")
        publish(m, str(cid), account)
    elif op in ("edit", "deleteMessage", "forward", "pin"):
        m = await client.get_message(cid, mid)
        if not m or m.id != mid or m.chat_id not in (None, cid):
            raise ValueError("Unknown source message")
        if op == "edit":
            if str(m.sender) != account or m.attaches:
                raise ValueError("Expected an outgoing text message")
            edited = await client.edit_message(cid, mid, req["text"])
            if not edited or edited.id != mid or edited.chat_id not in (None, cid):
                raise ValueError("Edit not confirmed")
            publish(edited, str(cid), account)
        elif op == "deleteMessage":
            if not await client.delete_message(cid, [mid], for_me=False):
                raise ValueError("Deletion not confirmed")
            emit(deleted={"chat": str(cid), "ids": [str(mid)]})
        elif op == "pin":
            if not await client.pin_message(cid, mid, notify_pin=False):
                raise ValueError("Pin not confirmed")
        else:
            target = int(req["target"])
            forwarded = await client.forward_message(target, mid, source_chat_id=cid)
            if not forwarded or not forwarded.id or forwarded.chat_id not in (None, target):
                raise ValueError("Forward not confirmed")
            publish(forwarded, str(target), account)
    elif op == "sendAlbum":
        files = [Path(file) for file in req["files"]]
        if not 2 <= len(files) <= 10:
            raise ValueError("Invalid album size")
        attachments = []
        for path in files:
            if not path.is_file() or not 0 < path.stat().st_size <= 24 * 1024 * 1024:
                raise ValueError("Invalid album media")
            kind = "video" if path.suffix.lower() == ".mp4" else "photo"
            attachments.append(upload_attachment(path, kind))
        sent = await client.send_message(cid, attachments=attachments)
        if not sent or not sent.id or sent.chat_id not in (None, cid):
            raise ValueError("Album not confirmed")
        publish(sent, str(cid), account)
    elif op == "avatar":
        chat = await client.get_chat(cid)
        url = chat.base_icon_url
        if not url:
            peer = next(p for p in chat.participants if str(p) != account)
            url = (await client.get_users([peer]))[0].base_url
        return await fetch_asset(url)
    elif op == "download":
        m = await client.get_message(cid, mid)
        if not m or m.id != mid or m.chat_id not in (None, cid):
            raise ValueError()
        item, owner = selected_attachment(m, req["index"])
        kind = getattr(item.type, "value", item.type)
        owner_chat = getattr(owner, "chat_id", None) or (m.link.chat_id if req["index"] < 0 else cid)
        owner_id = owner.id
        if kind == "FILE":
            request = await client.get_file_by_id(owner_chat, owner_id, item.file_id)
            if not request or request.unsafe:
                raise ValueError()
            url = request.url
        elif kind == "VIDEO":
            url = (await client.get_video_by_id(owner_chat, owner_id, item.video_id)).url
        elif kind == "PHOTO":
            url = item.base_url
        elif kind in ("STICKER", "AUDIO"):
            url = item.url
        else:
            raise ValueError()
        return await fetch_asset(url)
    else:
        raise ValueError()


async def sync(client, account, heads, known_chats=None):
    marker, seen, chats = None, set(), []
    while True:
        page = await client.fetch_chats(marker)
        fresh = [x for x in page if x.id not in seen]
        if not fresh:
            break
        marker = min(x.last_event_time for x in fresh)
        ids = [peer_id(chat, account) for chat in fresh if not chat.title]
        ids.extend(c.last_message.sender for c in fresh if c.last_message and str(c.last_message.sender) != account)
        await resolve_names(client, ids)
        for chat in fresh:
            seen.add(chat.id)
            chats.append((chat.id, str(chat.last_message.id) if chat.last_message else None))
            if known_chats is not None:
                known_chats.add(chat.id)
            publish_chat(chat, account)
            if chat.last_message:
                publish(chat.last_message, str(chat.id), account)

    for chat_id, last_id in chats:
        cid = str(chat_id)
        checkpoint = heads.get(cid) or {}
        head, resume = checkpoint.get("head"), checkpoint.get("resume")
        if not resume and head and last_id == head:
            continue
        cursor, found, newest, exhausted = (
            resume,
            False,
            checkpoint.get("newest"),
            False,
        )
        for _ in range(10):
            items = await client.fetch_history(
                chat_id, backward=100, **({"from_time": cursor} if cursor else {})
            )
            if not items:
                exhausted = True
                break
            newest = newest or str(max(items, key=lambda m: m.time).id)
            await resolve_authors(client, items, account)
            for m in items:
                if str(m.id) == head:
                    found = True
                publish(m, cid, account)
            oldest = min(m.time for m in items)
            if found or oldest == cursor:
                exhausted = found or len(items) < 100
                break
            cursor = oldest
        emit(
            checkpoint=cid,
            head=newest if exhausted else head,
            resume=None if exhausted else cursor,
            newest=None if exhausted else newest,
            gap=not exhausted or bool(head and not found),
        )
    emit(done=True)


async def serve_requests(client, account, known_chats):
    syncing = None

    async def sync_in_background(heads):
        try:
            await sync(client, account, heads, known_chats)
        except Exception as exc:
            emit(syncError=type(exc).__name__)

    try:
        while True:
            req = await receive()
            if "heads" in req:
                if syncing is None or syncing.done():
                    syncing = asyncio.create_task(sync_in_background(req["heads"]))
                continue
            if req.get("account") != account or not (req.get("op") or req.get("text")):
                continue
            try:
                remaining = (req["deadline"] - time.time() * 1000) / 1000
                if remaining <= 0:
                    raise TimeoutError()
                async with asyncio.timeout(remaining):
                    if req.get("op") == "isReady":
                        emit(sent=req["seq"], ok=client.is_connected)
                    elif req.get("op"):
                        data = await action(client, account, req)
                        emit(sent=req["seq"], ok=True, data=data)
                    else:
                        reply = req.get("replyToMessageID")
                        sent = await client.send_message(
                            int(req["chat"]), req["text"], reply_to=int(reply) if reply else None
                        )
                        emit(sent=req["seq"], ok=bool(sent.id), messageId=str(sent.id) if sent.id else None)
                        if sent.id:
                            publish(sent, req["chat"], account)
            except Exception:
                emit(sent=req["seq"], ok=False)
    finally:
        if syncing is not None:
            syncing.cancel()
            await asyncio.gather(syncing, return_exceptions=True)


async def main():
    init = await receive()
    login = Login()
    cfg = ExtraConfig(
        store=Vault(init.get("vault")),
        telemetry=False,
        reconnect=False,
        relogin=False,
        password_max_attempts=1,
    )
    client = WebClient(
        auth_flow=QrAuthFlow(login, password_provider=login), extra_config=cfg
    )
    try:
        await client.connect()
        account = str(client.me.contact.id)

        known_chats = set()

        @client.on_message()
        async def incoming(m, *args):
            await publish_incoming(client, m, account, known_chats)

        @client.on_message_edit()
        async def edited(m, *args):
            await publish_incoming(client, m, account, known_chats)

        @client.on_message_delete()
        async def deleted(event, *args):
            emit(deleted={
                "chat": str(event.chat_id),
                "ids": [str(mid) for mid in event.message_ids],
            })

        emit(account=account)
        async def watch_connection():
            while client.is_connected:
                await asyncio.sleep(1)
            # Notify the parent before shutdown because stdin may be awaiting a line.
            emit(failure="ConnectionError", retry=True)

        requests = asyncio.create_task(serve_requests(client, account, known_chats))
        connection = asyncio.create_task(watch_connection())
        try:
            done, _ = await asyncio.wait((requests, connection), return_when=asyncio.FIRST_COMPLETED)
            for task in done:
                task.result()
        finally:
            requests.cancel()
            connection.cancel()
            await asyncio.gather(requests, connection, return_exceptions=True)
    finally:
        await client.close()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except Exception as exc:
        transient = isinstance(exc, (ConnectionError, TimeoutError, OSError)) or type(
            exc
        ).__name__ in (
            "ConnectionClosedError",
            "ConnectionClosedOK",
            "WebSocketConnectionError",
        )
        import traceback

        line = next(
            (
                f.lineno
                for f in reversed(traceback.extract_tb(exc.__traceback__))
                if f.filename == __file__
            ),
            0,
        )
        if type(exc).__name__ == "ValidationError" and hasattr(exc,"errors"):
            import re
            error=exc.errors(include_input=False,include_context=False,include_url=False)[0]
            names=[v for v in error["loc"] if isinstance(v,str) and re.fullmatch("[a-zA-Z_]{1,32}",v)]
            line=str(line)+" "+".".join(names[-4:])+" "+error["type"]
        emit(failure=type(exc).__name__, retry=transient, line=line)
