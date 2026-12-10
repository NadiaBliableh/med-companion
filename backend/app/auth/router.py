from fastapi import APIRouter, Depends, Request, Response

from app.auth.schemas import (
    LoginRequest,
    LoginResponse,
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
