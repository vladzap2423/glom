"""Offline checks for MAX live updates, uploads and request scheduling."""

import asyncio
import tempfile
import time
import unittest
from pathlib import Path
from types import SimpleNamespace as N
from unittest.mock import AsyncMock, patch

from tricore.adapters import max_worker as worker


def message(chat=42, sender=7, mid=19):
    return N(chat_id=chat, sender=sender, id=mid, time=10, text="Hello",
             attaches=[], reaction_info=None, link=None)


class MaxLiveTests(unittest.IsolatedAsyncioTestCase):
    async def test_resolves_new_chat_and_first_message(self):
        chat = N(id=42, participants={7: 0, 1: 0}, type="DIALOG",
                 title=None, new_messages=1)
        client = N(get_chat=AsyncMock(return_value=chat), get_users=AsyncMock(return_value=[
            N(id=7, names=[N(name=None, first_name="Ada", last_name="Lovelace")])
        ]))
        with patch.object(worker, "_sender_names", {}), patch.object(worker, "emit") as emit:
            known = set()
            await worker.publish_incoming(client, message(), "1", known)
            await worker.publish_incoming(client, message(mid=20), "1", known)
            self.assertEqual(known, {42})
            client.get_chat.assert_awaited_once_with(42)
            client.get_users.assert_awaited_once_with([7])
            header, first, second = [call.kwargs for call in emit.call_args_list]
            self.assertEqual(header["title"], "Ada Lovelace")
            self.assertEqual(first["author"], "Ada Lovelace")
            self.assertEqual(second["mid"], "20")
            self.assertTrue(first["live"])

    async def test_publishes_message_when_contact_and_chat_requests_fail(self):
        client = N(get_chat=AsyncMock(side_effect=RuntimeError), get_users=AsyncMock(side_effect=RuntimeError))
        with patch.object(worker, "_sender_names", {}), patch.object(worker, "emit") as emit:
            await worker.publish_incoming(client, message(), "1", set())
            self.assertEqual(emit.call_args.kwargs["author"], "7")
            self.assertTrue(emit.call_args.kwargs["live"])

    async def test_send_and_mark_read_finish_while_sync_is_blocked(self):
        requests = asyncio.Queue()
        started = asyncio.Event()
        sync_canceled = asyncio.Event()
        finished = asyncio.Event()

        async def hold_sync(*args):
            started.set()
            try:
                await asyncio.Future()
            finally:
                sync_canceled.set()

        def emitted(**event):
            if event.get("sent") == 2:
                finished.set()

        read = AsyncMock()
        client = N(api=N(messages=N(read_message=read)), send_message=AsyncMock(return_value=message(sender=1)))
        with (
            patch.object(worker, "receive", requests.get),
            patch.object(worker, "sync", hold_sync),
            patch.object(worker, "emit", side_effect=emitted),
        ):
            server = asyncio.create_task(worker.serve_requests(client, "1", set()))
            try:
                await requests.put({"heads": {}})
                await asyncio.wait_for(started.wait(), 1)
                common = dict(account="1", chat="42", deadline=time.time() * 1000 + 5000)
                await requests.put(dict(common, seq=1, op="markRead", id="19"))
                await requests.put(dict(common, seq=2, text="Hello"))
                await asyncio.wait_for(finished.wait(), 1)
                read.assert_awaited_once_with(19, 42)
                client.send_message.assert_awaited_once_with(42, "Hello", reply_to=None)
            finally:
                server.cancel()
                await asyncio.gather(server, return_exceptions=True)
            self.assertTrue(sync_canceled.is_set())

    async def test_upload_voice_with_supplied_duration(self):
        client = N(send_message=AsyncMock(return_value=message(sender=1)))
        with tempfile.TemporaryDirectory() as tmp, patch.object(worker, "emit"):
            path = Path(tmp, "recording.ogg")
            path.write_bytes(b"OggS" + bytes(22) + bytes([1, 8]) + b"OpusHead")
            await worker.action(client, "1", dict(op="upload", chat="42", file=str(path), kind="voice", duration=1.25))
            attachment = client.send_message.await_args.kwargs["attachments"][0]
            self.assertIsInstance(attachment, worker.Voice)
            self.assertEqual(attachment.duration, 1250)

            path.write_bytes(b"not audio")
            with self.assertRaises(ValueError):
                await worker.action(client, "1", dict(op="upload", chat="42", file=str(path), kind="voice", duration=1))
            self.assertEqual(client.send_message.await_count, 1)

    def test_attachment_types_and_metadata(self):
        path = Path("example.mp4")
        self.assertIsInstance(worker.upload_attachment(path, "video"), worker.Video)
        self.assertIsInstance(worker.upload_attachment(Path("example.png"), "photo"), worker.Photo)
        self.assertIsInstance(worker.upload_attachment(path, "document"), worker.File)
        self.assertIsInstance(worker.upload_attachment(Path("example.mp3"), "audio"), worker.File)
        item = message()
        item.attaches = [N(type="AUDIO", duration=2500), N(type="FILE", name="example.mp3")]
        _, files, _ = worker.message_content(item)
        self.assertEqual([(f["kind"], f["mimeType"]) for f in files],
                         [("voice", "audio/ogg"), ("audio", "audio/mpeg")])
        self.assertEqual(files[0]["duration"], 2.5)
