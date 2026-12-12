from fastapi import APIRouter, BackgroundTasks, Depends, Request, Response
from fastapi.responses import JSONResponse

from app.auth.schemas import (
    AccountResponse,
    DeviceCodeResponse,
    DeviceDecisionResponse,
    DeviceRequestInfo,
    DeviceSessionsResponse,
    DeviceTokenRequest,
    DeviceUserCodeRequest,
    EmailChangeRequest,
    EmailChangeVerifyRequest,
    LoginRequest,
    LoginResponse,
    PasswordChangeRequest,
    PasswordForgotRequest,
    PasswordForgotResponse,
    PasswordResetRequest,
    PasswordResetResponse,
    PhoneChangeRequest,
    PhoneCodeSentResponse,
    PhoneVerifyRequest,
    SessionsRevokedResponse,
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
from app.auth import account, devices, pairing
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
          background: BackgroundTasks,
          lang: str = Depends(request_language)):
    client_ip = request.client.host if request.client else None
    # الجهاز من X-Device-Id / X-Device-Name (أو User-Agent). دخول من جهاز جديد
    # يرسل تنبيهًا بالإيميل بعد الردّ.
    result = login_user(body, client_ip, lang, devices.device_from_request(request),
                        background.add_task)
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
def signup_verify(body: SignupVerifyRequest, request: Request, response: Response,
                  lang: str = Depends(request_language)):
    """المرحلة 2: الرمز صحيح ⇒ يُنشأ الحساب ويُعاد توكن دخول."""
    result = verify_signup(body, lang, devices.device_from_request(request))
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


# ------------------------------------------------------------------ الأجهزة المتصلة
@router.get("/sessions", response_model=DeviceSessionsResponse)
def sessions_list(response: Response, session=Depends(get_current_session)):
    """الجلسات الفعّالة للحساب (الأجهزة المتصلة). الحالية أولًا ومعلَّمة current."""
    response.headers["Cache-Control"] = "no-store"
    return devices.list_sessions(session)


@router.post("/sessions/revoke-others", response_model=SessionsRevokedResponse)
def sessions_revoke_others(response: Response, session=Depends(get_current_session)):
    """يسجّل الخروج من كل الأجهزة غير هذا الجهاز."""
    response.headers["Cache-Control"] = "no-store"
    return devices.revoke_other_sessions(session)


@router.delete(
    "/sessions/{session_id}",
    status_code=204,
    responses={404: {"description": "Not a session of this account, or already signed out"}},
)
def sessions_revoke(session_id: int, session=Depends(get_current_session),
                    lang: str = Depends(request_language)):
    """يسجّل الخروج من جهاز واحد (جلسات الحساب نفسه فقط)."""
    devices.revoke_session(session, session_id, lang)
    return Response(status_code=204, headers={"Cache-Control": "no-store"})


# ------------------------------------------------------------------ ربط جهاز بكود (RFC 8628)
@router.post(
    "/device/code",
    response_model=DeviceCodeResponse,
    responses={429: {"description": "Too many code requests from this IP"}},
)
def device_code(request: Request, response: Response,
                lang: str = Depends(request_language)):
    """النظارة أو المحطة تطلب كودًا. بلا دخول. device_code يبقى في الجهاز،
    و user_code يُعرَض للطالب ليكتبه في التطبيق."""
    result = pairing.start_device_authorization(
        devices.device_from_request(request), _ip(request), lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/device/token",
    response_model=LoginResponse,
    responses={400: {"description": "RFC 8628 error: authorization_pending, slow_down, "
                                    "access_denied, expired_token or invalid_grant"}},
)
def device_token(body: DeviceTokenRequest):
    """الجهاز يسأل كل `interval` ثانية. عند الموافقة: توكن جلسة محطة (12 ساعة)،
    مرة واحدة. قبلها: 400 بجسم {"error": ...} كما في RFC 8628."""
    headers = {"Cache-Control": "no-store"}
    try:
        result = pairing.poll_device_token(body.device_code)
    except pairing.DeviceTokenError as exc:
        return JSONResponse(status_code=400, content=exc.body(), headers=headers)
    return JSONResponse(
        content=LoginResponse(**result).model_dump(mode="json"), headers=headers)


_PAIRING_ERRORS = {
    400: {"description": "The code is not correct or has expired"},
    429: {"description": "Too many wrong codes for this account from this IP"},
}


@router.post("/device/lookup", response_model=DeviceRequestInfo, responses=_PAIRING_ERRORS)
def device_lookup(body: DeviceUserCodeRequest, request: Request, response: Response,
                  session=Depends(get_current_session),
                  lang: str = Depends(request_language)):
    """قبل الموافقة: اسم الجهاز ووقت الطلب، ليتأكد الطالب أنه جهازه."""
    response.headers["Cache-Control"] = "no-store"
    return pairing.lookup_device_request(session, body, _ip(request), lang)


@router.post("/device/approve", response_model=DeviceDecisionResponse,
             responses=_PAIRING_ERRORS)
def device_approve(body: DeviceUserCodeRequest, request: Request, response: Response,
                   session=Depends(get_current_session),
                   lang: str = Depends(request_language)):
    """الطالب يوافق من التطبيق: الجهاز يدخل في سؤاله التالي."""
    response.headers["Cache-Control"] = "no-store"
    return pairing.approve_device_request(session, body, _ip(request), lang)


@router.post("/device/deny", response_model=DeviceDecisionResponse,
             responses=_PAIRING_ERRORS)
def device_deny(body: DeviceUserCodeRequest, request: Request, response: Response,
                session=Depends(get_current_session),
                lang: str = Depends(request_language)):
    """الطالب يرفض: الجهاز يأخذ access_denied."""
    response.headers["Cache-Control"] = "no-store"
    return pairing.deny_device_request(session, body, _ip(request), lang)


# ------------------------------------------------------------------ تعديل الحساب
def _ip(request: Request):
    return request.client.host if request.client else None


@router.get("/account", response_model=AccountResponse)
def account_read(response: Response, session=Depends(get_current_session)):
    response.headers["Cache-Control"] = "no-store"
    return account.get_account(session)


@router.post(
    "/account/password",
    response_model=PasswordResetResponse,
    responses={
        400: {"description": "The current password is not correct"},
        422: {"description": "The new password does not meet the policy, or equals the current one"},
        429: {"description": "Too many wrong attempts on the current password"},
    },
)
def account_password(body: PasswordChangeRequest, request: Request, response: Response,
                     background: BackgroundTasks,
                     session=Depends(get_current_session),
                     lang: str = Depends(request_language)):
    """يغيّر كلمة السر ويلغي كل الجلسات الأخرى (هذه الجلسة تبقى)."""
    result = account.change_password(session, body, _ip(request), lang, background.add_task)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/account/email",
    response_model=SignupPendingResponse,
    responses={
        400: {"description": "The current password is not correct"},
        409: {"description": "This e-mail cannot be used"},
        422: {"description": "Invalid e-mail, or the same as the current one"},
        429: {"description": "Too many attempts, or a code was sent too recently"},
        503: {"description": "E-mail could not be sent / is not configured"},
    },
)
def account_email(body: EmailChangeRequest, request: Request, response: Response,
                  session=Depends(get_current_session),
                  lang: str = Depends(request_language)):
    """يرسل رمزًا إلى الإيميل الجديد. إيميل الحساب لا يتغيّر قبل تأكيد الرمز."""
    result = account.start_email_change(session, body, _ip(request), lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/account/email/resend", response_model=SignupPendingResponse)
def account_email_resend(response: Response,
                         session=Depends(get_current_session),
                         lang: str = Depends(request_language)):
    result = account.resend_email_change(session, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/account/email/verify",
    response_model=AccountResponse,
    responses={
        400: {"description": "Wrong or expired code"},
        409: {"description": "This e-mail cannot be used"},
    },
)
def account_email_verify(body: EmailChangeVerifyRequest, response: Response,
                         background: BackgroundTasks,
                         session=Depends(get_current_session),
                         lang: str = Depends(request_language)):
    """الرمز صحيح ⇒ يتغيّر الإيميل، تُلغى الجلسات الأخرى (هذه تبقى)، ويُرسَل
    تنبيه إلى الإيميل القديم."""
    result = account.verify_email_change(session, body, lang, background.add_task)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/account/phone",
    response_model=AccountResponse,
    responses={
        400: {"description": "The current password is not correct"},
        409: {"description": "This phone number cannot be used"},
        422: {"description": "Invalid phone number"},
        429: {"description": "Too many wrong attempts on the current password"},
    },
)
def account_phone(body: PhoneChangeRequest, request: Request, response: Response,
                  session=Depends(get_current_session),
                  lang: str = Depends(request_language)):
    """كلمة السر الحالية + رقم جديد بصيغة E.164؛ يصبح غير مؤكَّد
    (phone_verified = FALSE)."""
    result = account.change_phone(session, body, _ip(request), lang)
    response.headers["Cache-Control"] = "no-store"
    return result


_SMS_OFF = {"description": "SMS verification is not available (SMS_PROVIDER=none)"}


@router.post(
    "/account/phone/verify/send",
    response_model=PhoneCodeSentResponse,
    responses={
        409: {"description": "The phone number is already verified"},
        422: {"description": "The account has no phone number"},
        429: {"description": "A code was sent too recently, or too many this hour"},
        503: _SMS_OFF,
    },
)
def account_phone_verify_send(response: Response,
                              session=Depends(get_current_session),
                              lang: str = Depends(request_language)):
    """يرسل رمز SMS إلى رقم الحساب. ما دام SMS_PROVIDER=none: 503 برسالة واضحة."""
    result = account.send_phone_code(session, lang)
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post(
    "/account/phone/verify",
    response_model=AccountResponse,
    responses={400: {"description": "Wrong or expired code"}, 503: _SMS_OFF},
)
def account_phone_verify(body: PhoneVerifyRequest, response: Response,
                         session=Depends(get_current_session),
                         lang: str = Depends(request_language)):
    """الرمز صحيح ⇒ phone_verified = TRUE."""
    result = account.verify_phone_code(session, body, lang)
    response.headers["Cache-Control"] = "no-store"
    return result
