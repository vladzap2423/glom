import unittest
from types import SimpleNamespace as Obj
from unittest.mock import patch
from tricore.adapters import max_worker as worker


class Fixture:
    def __init__(self):
        self.calls = 0

    async def fetch_chats(self, marker):
        return (
            []
            if marker
            else [
                Obj(
                    id=17,
                    title="Local",
                    new_messages=0,
                    last_event_time=42,
                    last_message=Obj(
                        id=40,
                        time=40,
                        text="Fixture",
                        sender=2,
                        attaches=[],
                        link=None,
                        reaction_info=None,
                    ),
                )
            ]
        )

    async def fetch_history(self, chat, backward, from_time=41):
        self.calls += 1
        i = from_time - 1
        return (
            [
                Obj(
                    id=i,
                    time=i,
                    text="Fixture",
                    sender=2,
                    attaches=[],
                    link=None,
                    reaction_info=None,
                )
            ]
            if i > 0
            else []
        )


class SyncTests(unittest.IsolatedAsyncioTestCase):
    async def test_resolve_group_senders(self):
        from unittest.mock import AsyncMock
        client=Obj(get_users=AsyncMock(return_value=[Obj(id=77,names=[Obj(name="Alex")])]))
        with patch.object(worker, "_sender_names", {}):
            items=[Obj(sender=77),Obj(sender=77),Obj(sender=1)]
            await worker.resolve_authors(client,items,"1")
            await worker.resolve_authors(client,items,"1")
            client.get_users.assert_awaited_once_with([77])
            self.assertEqual(worker._sender_names[77],"Alex")

    async def test_checkpoint_resume(self):
        client, events = Fixture(), []
        heads = {"17": {"head": "23"}}
        with patch.object(worker, "emit", side_effect=lambda **x: events.append(x)):
            await worker.sync(client, "1", heads)
            checkpoint = events[-2]
            self.assertTrue(checkpoint["gap"])
            self.assertEqual(checkpoint["resume"], 31)
            await worker.sync(client, "1", {"17": checkpoint})
            self.assertFalse(events[-2]["gap"])
            self.assertEqual(events[-2]["head"], "40")
            n = client.calls
            await worker.sync(client, "1", {"17": events[-2]})
            self.assertEqual(client.calls, n)

    async def test_no_arbitrary_media_origin(self):
        for url in (
            "http://max.ru/test",
            "https://127.0.0.1/test",
            "https://max.ru.example.com/test",
        ):
            with self.assertRaises(ValueError):
                await worker.fetch_asset(url)
