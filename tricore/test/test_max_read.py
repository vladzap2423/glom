import unittest
from unittest.mock import AsyncMock
from types import SimpleNamespace
from tricore.adapters.max_worker import action


class MaxReadTest(unittest.IsolatedAsyncioTestCase):
    async def test_mark_read_uses_message_and_chat(self):
        read = AsyncMock(return_value=None)
        client = SimpleNamespace(api=SimpleNamespace(messages=SimpleNamespace(read_message=read)))
        await action(client, "test", {"op": "markRead", "chat": "42", "id": "123"})
        read.assert_awaited_once_with(123, 42)

    async def test_invalid_message_is_rejected(self):
        read = AsyncMock()
        client = SimpleNamespace(api=SimpleNamespace(messages=SimpleNamespace(read_message=read)))
        with self.assertRaises(ValueError):
            await action(client, "test", {"op": "markRead", "chat": "42", "id": "0"})
        read.assert_not_awaited()

