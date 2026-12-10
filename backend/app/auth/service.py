from fastapi import HTTPException

from app.auth.schemas import LoginRequest
from app.database import get_connection
from app.security import (
    generate_session_token,
    hash_password,
    hash_session_token,
    verify_password,
)


# مدة الجلسة في النسخة التجريبية
SESSION_HOURS = 8

# لإجراء تحقق بكلمة المرور حتى عندما يكون البريد غير موجود
DUMMY_PASSWORD_HASH = hash_password(generate_session_token())


def issue_session(connection, user_id):
    """ينشئ جلسة دخول ويعيد (التوكن، وقت الانتهاء). يُحفَظ hash التوكن فقط."""
    token = generate_session_token()
    session = connection.execute(
        """
        INSERT INTO public.auth_sessions (
            user_id,
            token_hash,
            expires_at
        )
        VALUES (
            %s,
            %s,
            CURRENT_TIMESTAMP + (%s * INTERVAL '1 hour')
        )
        RETURNING expires_at;
        """,
        (user_id, hash_session_token(token), SESSION_HOURS),
    ).fetchone()
    return token, session["expires_at"]


def login_user(body: LoginRequest):
    email = str(body.email).strip().lower()

    with get_connection() as connection:
        user = connection.execute(
            """
            SELECT
                id,
                full_name,
                email,
                password_hash,
                role,
                is_active
            FROM public.users
            WHERE LOWER(TRIM(email)) = %s;
            """,
            (email,),
        ).fetchone()

    stored_hash = (
        user["password_hash"]
        if user is not None
        else DUMMY_PASSWORD_HASH
    )

    password_valid = verify_password(body.password, stored_hash)

    if user is None or not password_valid or not user["is_active"]:
        raise HTTPException(
            status_code=401,
            detail="Invalid email or password.",
            headers={"WWW-Authenticate": "Bearer"},
        )

    with get_connection() as connection:
        token, expires_at = issue_session(connection, user["id"])

    return {
        "access_token": token,
        "token_type": "bearer",
        "expires_at": expires_at,
        "user": {
            "id": user["id"],
            "full_name": user["full_name"],
            "email": user["email"],
            "role": user["role"],
        },
    }


def logout_session(session_id):
    with get_connection() as connection:
        connection.execute(
            """
            UPDATE public.auth_sessions
            SET revoked_at = CURRENT_TIMESTAMP
            WHERE id = %s
              AND revoked_at IS NULL;
            """,
            (session_id,),
        )
