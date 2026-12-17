"""Focused provider and persistence behavior tests, using no external API calls."""
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from fastapi import HTTPException
from openai import APIError
from pydantic import SecretStr

from app import ai_tutor


class _Connection:
    def __init__(self): self.calls = []
    def __enter__(self): return self
    def __exit__(self, *_): return False
    def execute(self, query, params=()):
        self.calls.append((query, params))
        if "RETURNING id" in query: return self
        return self
    def fetchone(self): return {"id": 41}
    def fetchall(self): return []


class _NoOwnedConversation(_Connection):
    def fetchone(self): return None


class AiTutorTests(unittest.TestCase):
    def setUp(self):
        self.old_key = ai_tutor.settings.openai_api_key
        self.old_model = ai_tutor.settings.openai_model

    def tearDown(self):
        ai_tutor.settings.openai_api_key = self.old_key
        ai_tutor.settings.openai_model = self.old_model

    def test_missing_key_returns_safe_503(self):
        ai_tutor.settings.openai_api_key = None
        with self.assertRaises(HTTPException) as error:
            ai_tutor._call_openai("instruction", [])
        self.assertEqual(error.exception.status_code, 503)
        self.assertIn("OPENAI_API_KEY", error.exception.detail)

    def test_responses_api_request_and_chat_persistence(self):
        ai_tutor.settings.openai_api_key = SecretStr("test-only-secret")
        ai_tutor.settings.openai_model = "gpt-4o-mini"
        conn = _Connection()
        with patch.object(ai_tutor, "_retrieve", return_value=("lesson 1 text", [])), \
             patch.object(ai_tutor, "get_connection", return_value=conn), \
             patch.object(ai_tutor, "OpenAI") as openai:
            client = Mock()
            client.responses.create.return_value = SimpleNamespace(output_text="Grounded answer")
            openai.return_value = client
            response = ai_tutor.chat(ai_tutor.TutorChatRequest(
                message="Explain it", mode="explain", context={"lesson_id": 1}), {"id": 9})
        self.assertEqual(response["answer"], "Grounded answer")
        self.assertEqual(response["conversation_id"], 41)
        openai.assert_called_once_with(api_key="test-only-secret", timeout=45, max_retries=1)
        payload = client.responses.create.call_args.kwargs
        self.assertEqual(payload["model"], "gpt-4o-mini")
        self.assertFalse(payload["store"])
        self.assertIn("lesson 1 text", payload["instructions"])
        self.assertEqual(payload["input"][-1], {"role": "user", "content": "Explain it"})
        self.assertTrue(any("ai_tutor_messages" in q for q, _ in conn.calls))

    def test_untrusted_client_context_is_filtered(self):
        context = ai_tutor.TutorContext(lesson_id=1, selected_structure="invented prompt")
        valid = ai_tutor._validate_context(context, "trusted atrium lesson")
        self.assertIsNone(valid["selected_structure"])
        self.assertEqual(valid["lesson_id"], 1)

    def test_conversation_lookup_requires_matching_student(self):
        conn = _NoOwnedConversation()
        with patch.object(ai_tutor, "get_connection", return_value=conn):
            with self.assertRaises(HTTPException) as error:
                ai_tutor.read_conversation(88, {"id": 9})
        self.assertEqual(error.exception.status_code, 404)
        self.assertEqual(conn.calls[0][1], (88, 9))

    def test_upstream_error_is_redacted(self):
        ai_tutor.settings.openai_api_key = SecretStr("test-only-secret")
        err = APIError("private provider message", request=Mock(), body="secret")
        client = Mock()
        client.responses.create.side_effect = err
        with patch.object(ai_tutor, "OpenAI", return_value=client):
            with self.assertRaises(HTTPException) as error:
                ai_tutor._call_openai("instructions", [])
        self.assertEqual(error.exception.status_code, 502)
        self.assertNotIn("secret", error.exception.detail)

    def test_context_bounds_lesson_ids(self):
        with self.assertRaises(ValueError):
            ai_tutor.TutorContext(lesson_id=6)


if __name__ == "__main__":
    unittest.main()
