from fastapi import APIRouter, BackgroundTasks, Depends, Request, Response

from app.auth.schemas import (
    LoginRequest,
    LoginResponse,
    PasswordForgotRequest,
    PasswordForgotResponse,
    PasswordResetRequest,
    PasswordResetResponse,
    SignupPendingResponse,
    SignupRequest,
    SignupResendRequest,
    SignupVerifyRequest,
    UserResponse,
)
from app.auth.registration import (
    resend_signup_code,
    start_signup,
    verify_signup,
)
from app.auth.password_reset import request_password_reset, reset_password
from app.auth.service import login_user, logout_session
from app.dependencies import get_current_session
from app.i18n import request_language


router = APIRouter(prefix="/auth")


@router.post(
    "/login",
    response_model=LoginResponse,
    responses={
        401: {"description": "The details are not correct (one message for every reason)"},
        429: {"description": "Too many failed sign-ins for this account or from this IP"},
    },
)
def login(body: LoginRequest, request: Request, response: Response,
          lang: str = Depends(request_language)):
    client_ip = request.client.host if request.client else None
    result = login_user(body, client_ip, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get("/me", response_model=UserResponse)
def me(
    response: Response,
    session=Depends(get_current_session),
):
    response.headers["Cache-Control"] = "no-store"

    return {
        "id": session["id"],
        "full_name": session["full_name"],
        "email": session["email"],
        "role": session["role"],
    }


@router.post("/logout", status_code=204)
def logout(session=Depends(get_current_session)):
    logout_session(session["session_id"])

    return Response(
        status_code=204,
        headers={"Cache-Control": "no-store"},
    )


@router.post(
    "/signup",
    response_model=SignupPendingResponse,
    status_code=202,
    responses={
        409: {"description": "The account could not be created with these details"},
        422: {"description": "Invalid e-mail, phone, password or missing consent"},
        429: {"description": "A code was sent too recently, or too many sign-ups from this IP"},
        503: {"description": "E-mail could not be sent / is not configured"},
    },
)
def signup(body: SignupRequest, request: Request, response: Response,
           lang: str = Depends(request_language)):
    """المرحلة 1: يحفظ البيانات مؤقتًا ويرسل رمز التأكيد. لا حساب بعد."""
    # مع ‎--proxy-headers (انظر Dockerfile) هذا عنوان المتصفح الحقيقي لا عنوان Caddy.
    client_ip = request.client.host if request.client else None
    result = start_signup(body, client_ip, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/signup/verify",
    response_model=LoginResponse,
    status_code=201,
    responses={
        400: {"description": "Wrong or expired code"},
        409: {"description": "The account could not be created with these details"},
    },
)
def signup_verify(body: SignupVerifyRequest, response: Response,
                  lang: str = Depends(request_language)):
    """المرحلة 2: الرمز صحيح ⇒ يُنشأ الحساب ويُعاد توكن دخول."""
    result = verify_signup(body, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/signup/resend",
    response_model=SignupPendingResponse,
    responses={
        429: {"description": "Too soon, or too many codes this hour"},
        503: {"description": "E-mail could not be sent / is not configured"},
    },
)
def signup_resend(body: SignupResendRequest, response: Response,
                  lang: str = Depends(request_language)):
    result = resend_signup_code(body, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/password/forgot",
    response_model=PasswordForgotResponse,
    responses={
        429: {"description": "Too many reset requests from this IP"},
        503: {"description": "E-mail is not configured"},
    },
)
def password_forgot(body: PasswordForgotRequest, request: Request, response: Response,
                    background: BackgroundTasks,
                    lang: str = Depends(request_language)):
    """يرسل رمز إعادة التعيين إن كان الإيميل لحساب. الردّ نفسه في الحالتين،
    والإرسال بعد الردّ (فلا يُعرَف وجود الحساب من النص ولا من الوقت)."""
    client_ip = request.client.host if request.client else None
    result = request_password_reset(body, client_ip, lang, background.add_task)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/password/reset",
    response_model=PasswordResetResponse,
    responses={
        400: {"description": "Wrong or expired code"},
        422: {"description": "The new password does not meet the policy"},
    },
)
def password_reset(body: PasswordResetRequest, response: Response,
                   background: BackgroundTasks,
                   lang: str = Depends(request_language)):
    """رمز صحيح + كلمة سر مقبولة ⇒ تتغيّر كلمة السر وتُلغى كل الجلسات."""
    result = reset_password(body, lang, background.add_task)
    response.headers["Cache-Control"] = "no-store"
    return result
