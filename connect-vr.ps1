# connect-vr.ps1 - يوصّل نضّارة Quest باللابتوب لتجربة محطة المريض (WebXR).
#
# الفكرة: adb reverse يخلّي "localhost" داخل النضّارة = هذا اللابتوب.
# المتصفّح يعتبر localhost "سياق آمن"، فيشتغل WebXR والميكروفون بلا شهادة HTTPS،
# وبلا أي تعديل على API_BASE أو CORS.
#
# الاستعمال:  powershell -ExecutionPolicy Bypass -File .\connect-vr.ps1

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$WEB_PORT = 3000
$API_PORT = 8001
# الصفحة يقدّمها الباك-إند نفسه على /station (أصل واحد) - لا حاجة لخادم الويب.
$PAGE     = "http://localhost:$API_PORT/station/index.html?vr=1"

function Say($msg, $color = 'Gray') { Write-Host $msg -ForegroundColor $color }

# ---------- 1) إيجاد adb ----------
$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb) {
  $fallback = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
  if (Test-Path $fallback) { $adb = $fallback }
}
if (-not $adb) {
  Say "[x] ما لقيت adb." Red
  Say "    نزّلي Android SDK Platform Tools من:" Yellow
  Say "    https://developer.android.com/studio/releases/platform-tools" Yellow
  exit 1
}
Say "[1/4] adb: $adb" Green

# ---------- 2) الخادمان شغّالان؟ ----------
function Test-Served($port, $path) {
  try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$port$path" -TimeoutSec 4 -UseBasicParsing
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}
$webOk = Test-Served $WEB_PORT '/'            # تطبيق Flutter - اختياري
$apiOk = Test-Served $API_PORT '/station/index.html'

if (-not $apiOk) {
  Say "[x] الباك-إند مش شغّال على 127.0.0.1:$API_PORT" Red
  Say "    شغّليه من مجلّد backend:" Yellow
  Say "    .\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port $API_PORT" Yellow
}
if (-not $apiOk) { exit 1 }
Say "[2/4] الباك-إند شغّال ويقدّم الصفحة (المنفذ $API_PORT)" Green

# ---------- 3) النضّارة موصولة ومصرّح لها؟ ----------
& $adb start-server | Out-Null
$lines  = (& $adb devices) | Select-Object -Skip 1 | Where-Object { $_.Trim() }
$ready  = $lines | Where-Object { $_ -match "device$" -and $_ -notmatch 'unauthorized' }
$unauth = $lines | Where-Object { $_ -match 'unauthorized' }

if ($unauth) {
  Say "[x] النضّارة موصولة بس غير مصرّح لها." Red
  Say "    البسي النضّارة: رح تلاقي نافذة Allow USB debugging - اقبليها" Yellow
  Say "    وحطّي علامة Always allow from this computer، وبعدين شغّلي السكربت من جديد." Yellow
  exit 1
}
if (-not $ready) {
  Say "[x] ما في نضّارة موصولة." Red
  Say "    * وصّلي النضّارة بكبل USB-C (كبل بيانات، مش شحن فقط)" Yellow
  Say "    * وضع المطوّر لازم يكون مفعّل: تطبيق Meta Horizon بالجوال" Yellow
  Say "      الأجهزة > النضّارة > الإعدادات > Developer Mode" Yellow
  Say "    * البسي النضّارة واقبلي Allow USB debugging" Yellow
  exit 1
}
Say "[3/4] النضّارة جاهزة: $($ready -join ', ')" Green

# ---------- 4) تحويل المنافذ ----------
if ($webOk) { & $adb reverse "tcp:$WEB_PORT" "tcp:$WEB_PORT" | Out-Null }
& $adb reverse "tcp:$API_PORT" "tcp:$API_PORT" | Out-Null
Say "[4/4] تحويل المنافذ:" Green
(& $adb reverse --list) | Where-Object { $_.Trim() } | ForEach-Object { Say "      $_" }

Write-Host ""
Say "================================================================" Cyan
Say " جاهز. جوّة النضّارة: افتحي Meta Quest Browser واكتبي" Cyan
Write-Host ""
Say "   $PAGE" White
Write-Host ""
Say " ثم: سجّلي دخول > اختاري الحالة > اقبلي إذن الميكروفون" Cyan
Say " (الإذن قبل ENTER VR - داخل الجلسة الغامرة لا تظهر نافذة إذن)" Cyan
Say " ثم اضغطي ENTER VR" Cyan
Say "================================================================" Cyan
Write-Host ""
Say "التحكّم داخل النضّارة:" Gray
Say "  القبضة Grip امسكي  = احكي مع المريض" Gray
Say "  الزناد Trigger      = نقر على أزرار الشاشتين" Gray
Say "  A / X               = رجوع أمام المريض" Gray
Say "  العصا اليسرى        = مشي" Gray
Say "  العصا اليمنى        = لفّ / تمرير القوائم" Gray
Write-Host ""
Say "ملاحظة: إذا فصلتِ الكبل أو أعدتِ تشغيل النضّارة، شغّلي السكربت من جديد." DarkGray
