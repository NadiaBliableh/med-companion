"""ينشئ حساب طالب مباشرة في القاعدة (للتطوير والاختبار اليدوي).

يطبّق نفس قواعد التسجيل الحقيقي: الإيميل، رقم الجوال (E.164)، وسياسة كلمة السر.
الحساب يُنشأ مؤكَّد الإيميل (لا كود هنا). كلمة السر تُقرأ بلا إظهار ولا تُطبع.

التشغيل (من مجلد backend):
    .venv/Scripts/python.exe -m scripts.create_test_user
"""

from getpass import getpass

import psycopg

from app.auth.validation import (
    PASSWORD_MAX_LENGTH,
    PASSWORD_MIN_LENGTH,
    InvalidInput,
    normalize_email,
    normalize_phone,
)
from app.auth.pwned import check_password_policy
from app.database import get_connection
from app.security import hash_password

STUDY_YEARS = ("year_1", "year_2", "year_3", "year_4", "year_5", "year_6", "intern")


def main():
    full_name = input("Full name: ").strip()
    if not full_name or len(full_name) > 150:
        print("Name must contain between 1 and 150 characters.")
        return

    try:
        email = normalize_email(input("Email: "))
        phone_input = input("Mobile number (Enter to skip): ").strip()
        phone = normalize_phone(phone_input) if phone_input else None
    except InvalidInput as exc:
        print(exc.message("en"))
        return

    study_year = input(f"Study year {STUDY_YEARS} (Enter to skip): ").strip() or None
    if study_year is not None and study_year not in STUDY_YEARS:
        print("Unknown study year.")
        return

    password = getpass(
        f"Password ({PASSWORD_MIN_LENGTH}-{PASSWORD_MAX_LENGTH} characters, "
        "a phrase you can remember): ")
    if password != getpass("Confirm password: "):
        print("Passwords do not match.")
        return
    try:
        check_password_policy(password, email=email, full_name=full_name, phone=phone)
    except InvalidInput as exc:
        print(exc.message("en"))
        return

    password_hash = hash_password(password)

    try:
        with get_connection() as connection:
            user = connection.execute(
                """
                INSERT INTO public.users (
                    full_name, email, phone, password_hash, role, email_verified
                )
                VALUES (%s, %s, %s, %s, 'student', TRUE)
                RETURNING id, full_name, email, phone;
                """,
                (full_name, email, phone, password_hash),
            ).fetchone()

            connection.execute(
                """
                INSERT INTO public.student_profiles (
                    user_id, university, study_year, preferred_language
                )
                VALUES (%s, 'An-Najah National University', %s, 'ar');
                """,
                (user["id"], study_year),
            )

        # نطبع النجاح بعد حفظ المعاملة
        print("\nTest student created successfully.")
        print("User ID:", user["id"])
        print("Name:", user["full_name"])
        print("Email:", user["email"])
        print("Mobile:", user["phone"] or "(none)")

    except psycopg.errors.UniqueViolation:
        print("An account with this e-mail or mobile number already exists. "
              "No changes were made.")

    except psycopg.Error:
        print(
            "Could not create the student. "
            "Check the database connection and table definitions."
        )


if __name__ == "__main__":
    main()
