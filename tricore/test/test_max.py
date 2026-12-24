"""Offline checks. Never connect to MAX or load an account."""

import unittest
from tricore.adapters.max_worker import StickerAttachment, Message, Chat, LoginResponse
from pydantic import ValidationError


class StickerTests(unittest.TestCase):
    def test_optional_time(self):
        data = dict(
            _type="STICKER",
            url="test",
            stickerId=1,
            width=64,
            height=64,
            stickerType="STATIC",
            audio=False,
        )
        self.assertIsNone(StickerAttachment.model_validate(data).time)
        self.assertEqual(
            StickerAttachment.model_validate(dict(data, time=123)).time, 123
        )
        with self.assertRaises(ValidationError):
            StickerAttachment.model_validate(dict(data, time="bad"))
        for model in (Message, Chat, LoginResponse):
            schema = model.model_json_schema()["$defs"]["StickerAttachment"]
            self.assertNotIn("time", schema["required"])
            self.assertIn("stickerId", schema["required"])

    def test_callback_without_intent(self):
        from pymax.types.domain.attachments.keyboards.inline import CallbackButton

        button = dict(type="CALLBACK", text="Example", payload="example")
        self.assertIsNone(CallbackButton.model_validate(button).intent)
        self.assertEqual(CallbackButton.model_validate(dict(button, intent="default")).intent, "default")
        with self.assertRaises(ValidationError):
            CallbackButton.model_validate(dict(type="CALLBACK", text="Example"))
