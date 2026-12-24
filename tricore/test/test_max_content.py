import unittest
from types import SimpleNamespace as N
from tricore.adapters.max_worker import message_content, selected_attachment, safe_link

class ForwardLink:
    def __init__(self, message):
        self.message = message
        self.chat_name = "Source"

class ContentTests(unittest.TestCase):
    def test_vendor_forward(self):
        from tricore.adapters.max_worker import Message
        m = Message.model_validate(dict(id=9, type="USER", time=120, sender=44,
            link=dict(type="FORWARD", chatId=45, chatName="Test channel",
                message=dict(id=7, type="USER", time=118, sender=17, text="Meet",
                    attaches=[dict(_type="SHARE", title="Video call", url="https://example.org/call")]))))
        cards = []
        text, files, forward = message_content(m,cards)
        self.assertIn("Meet",text)
        self.assertIn("https://example.org/call",text)
        self.assertEqual(forward["author"], "Test channel")
        self.assertEqual(cards[0]["title"], "Video call")

    def test_forward_media_and_links(self):
        photo = N(type="PHOTO")
        file = N(type="FILE", name="report.pdf", size=123)
        original = N(text="Original", sender=123, attaches=[photo, file, N(type="SHARE", url="https://example.org/a")], elements=[])
        outer = N(text="", attaches=[], elements=[], link=ForwardLink(original))
        cards = []
        original.attaches[-1].title = "Title"
        body, files, forward = message_content(outer, cards)
        self.assertEqual(cards[0]["title"], "Title")
        self.assertIn("Original", body)
        self.assertIn("https://example.org/a", body)
        self.assertEqual(forward, {"author":"Source"})
        self.assertEqual([x["index"] for x in files], [-1,-2])
        self.assertIs(selected_attachment(outer, -2)[0], file)
        with self.assertRaises(ValueError):
            selected_attachment(outer, -4)

    def test_reject_unsafe_links_and_invalid_indices(self):
        for url in ["javascript:alert(1)", "https://user:pass@example.org", "file:///tmp/x"]:
            self.assertIsNone(safe_link(url))
        m = N(attaches=[], link=None)
        for index in [-1, 0, True, "0"]:
            with self.assertRaises(ValueError):
                selected_attachment(m, index)

if __name__ == "__main__":
    unittest.main()
