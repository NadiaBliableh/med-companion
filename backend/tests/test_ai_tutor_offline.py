"""Provider, route and persistence regressions without PostgreSQL or HTTP."""
import unittest
from unittest.mock import MagicMock, patch

from fastapi import HTTPException, Response
from pydantic import SecretStr

from app.ai_tutor import grounding, limits, provider, router
from app.config import settings


class TutorTests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.object(settings, "tutor_provider", "openai"))
        self.enterContext(patch.object(settings, "openai_api_key", SecretStr("fixture")))
        self.post = self.enterContext(patch.object(provider, "_post_json"))
        self.conn = MagicMock()
        self.conn.__enter__.return_value = self.conn
        self.enterContext(patch.object(router, "get_connection", return_value=self.conn))
        self.limit = self.enterContext(patch.object(router, "reserve_tutor_request"))
        self.select = self.enterContext(patch.object(grounding, "select"))
        self.select.return_value = grounding.Grounding(
            lesson=dict(key="cv_cycle", title="Cycle", title_ar="الدورة"),
            sections=[dict(section="overview", title="Cycle", text="trusted lesson text")])

    def ask(self, **kwargs):
        body = router.TutorChatRequest(message="Explain the cardiac cycle", **kwargs)
        return router.chat(body, Response(), {"id": 9}, "en")

    def test_missing_key_returns_safe_503(self):
        with patch.object(settings, "openai_api_key", None), self.assertRaises(HTTPException) as e:
            self.ask()
        self.assertEqual(e.exception.status_code, 503)
        self.assertEqual(e.exception.headers["X-Error-Code"], "tutor_not_configured")
        self.post.assert_not_called()

    def test_grounded_request_and_persistence(self):
        self.post.return_value = {"choices": [{"message": {"content": "Grounded answer"}}]}
        self.conn.execute.return_value.fetchone.return_value = {"id": 41}
        result = self.ask(context={"lesson_key": "cv_cycle"})
        self.assertEqual(result["answer"], "Grounded answer")
        self.assertEqual(result["conversation_id"], 41)
        self.limit.assert_called_once_with(9, "en")
        url, _, body, timeout = self.post.call_args.args
        self.assertEqual(url, provider.OPENAI_URL)
        self.assertEqual(timeout, settings.tutor_timeout_seconds)
        self.assertEqual(body["model"], settings.tutor_openai_model)
        self.assertFalse(body["store"])
        self.assertIn("trusted lesson text", body["messages"][0]["content"])
        self.assertEqual(body["messages"][-1], dict(role="user", content="Explain the cardiac cycle"))
        sql, args = self.conn.execute.call_args.args
        self.assertIn("ai_tutor_messages", sql)
        self.assertEqual(args, (41, "Explain the cardiac cycle", 41, "Grounded answer", "cv_cycle"))

    def test_untrusted_client_context_is_filtered(self):
        ctx = router.TutorContext(selected_structure="invented prompt", simulation_phase="atrium")
        valid = router._context_for_prompt(ctx, "trusted atrium lesson")
        self.assertIsNone(valid["selected_structure"])
        self.assertEqual(valid["simulation_phase"], "atrium")

    def test_conversation_lookup_requires_matching_student(self):
        self.conn.execute.return_value.fetchone.return_value = None
        with self.assertRaises(HTTPException) as e:
            router.read_conversation(88, Response(), {"id": 9}, "en")
        self.assertEqual(e.exception.status_code, 404)
        self.assertEqual(self.conn.execute.call_args.args[1], (88, 9))
        with self.assertRaises(HTTPException) as e:
            self.ask(conversation_id=88)
        self.assertEqual(e.exception.status_code, 404)
        self.post.assert_not_called()

    def test_upstream_error_is_redacted(self):
        self.post.side_effect = TimeoutError("private provider message")
        with self.assertRaises(HTTPException) as e:
            self.ask()
        self.assertEqual(e.exception.status_code, 502)
        self.assertNotIn("private", e.exception.detail)

    def test_context_bounds_lesson_keys(self):
        for key in ("6", "cv cycle", "x" * 61):
            with self.assertRaises(ValueError):
                router.TutorContext(lesson_key=key)

    def test_invalid_provider_content(self):
        self.post.return_value = {"choices": [{"message": {"content": ["invalid"]}}]}
        with self.assertRaises(HTTPException) as e:
            self.ask()
        self.assertEqual(e.exception.status_code, 502)

    def test_rate_limit_is_scoped_and_localized(self):
        with patch.object(limits, "get_connection", return_value=self.conn), \
             patch.object(settings, "tutor_max_per_hour", 1):
            self.conn.execute.return_value.fetchone.return_value = {"n": 1, "oldest_age": 45}
            with self.assertRaises(HTTPException) as error:
                limits.reserve_tutor_request(9, "ar")
            self.assertEqual(error.exception.status_code, 429)
            self.assertEqual(error.exception.headers["Retry-After"], "3555")
            self.assertEqual(error.exception.detail, limits.MESSAGES["tutor_rate_limited"][0])
            self.assertEqual(self.conn.execute.call_args.args[1][0], limits.tutor_attempt_key(9))
            self.conn.execute.return_value.fetchone.return_value = {"n": 0, "oldest_age": None}
            limits.reserve_tutor_request(10)
            self.assertEqual(self.conn.execute.call_args.args[1],
                             (limits.tutor_attempt_key(10), limits.TUTOR_ATTEMPT_IP))

    def test_personal_advice_never_reaches_provider(self):
        self.conn.execute.return_value.fetchone.return_value = {"id": 42}
        body = router.TutorChatRequest(message="My father has AF, what should he take?")
        result = router.chat(body, Response(), {"id": 9}, "en")
        self.assertTrue(result["refused"])
        self.assertEqual(result["conversation_id"], 42)
        self.limit.assert_called_once_with(9, "en")
        self.post.assert_not_called()


if __name__ == "__main__":
    unittest.main()
