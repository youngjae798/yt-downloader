# YT 다운로더

yt-dlp로 유튜브 영상(MP4)이나 음성(MP3)을 받는 개인용 도구입니다. 브라우저 페이지에 주소를 넣고 버튼을 누르면 이 컴퓨터에서 yt-dlp가 실행됩니다. 재생목록 주소를 넣으면 목록의 영상을 차례로 모두 받습니다.

Windows 버전(루트)과 Mac 버전(`mac/`)이 있습니다. 화면과 동작은 같게 맞춰 두었으니 **한쪽을 고치면 다른 쪽에도 같은 변경을 적용하세요.**

## 파일 구성

| 파일 | 역할 |
|---|---|
| `web.bat` | Windows 실행용. 더블클릭하면 서버가 켜지고 브라우저가 열림 |
| `web/server.ps1` | Windows 로컬 웹서버(PowerShell 5.1, `System.Net.HttpListener`). 설치할 것 없음 |
| `web/index.html` | Windows 화면. 주소 입력, 붙여넣기 / 초기화 / 다운로드 / 중지 버튼, MP4·MP3 선택, 실시간 로그 |
| `yt-dlp.exe` | 다운로더 본체. 실행할 때마다 `-U`로 자동 업데이트됨. 받자마자 쓸 수 있게 git에 넣음(업데이트되면 변경으로 표시됨) |
| `ffmpeg.exe`, `ffprobe.exe` | MP4 합치기·MP3 변환용. `yt-dlp.exe` 옆에 두어 PATH 설정 없이 동작. git에 넣음(각 약 80MB) |
| `mac/web.command` | Mac 실행용. Finder에서 더블클릭 |
| `mac/web/server.py` | Mac 로컬 웹서버(Python 표준 라이브러리만 사용) |
| `mac/web/index.html` | Mac 화면. Windows 화면과 거의 같음(글꼴, 저장 폴더 표시 방식만 다름) |
| `mac/README.md` | Mac 사용자용 설치·사용 안내 |
| `README.md` | GitHub 첫 화면. Windows 사용법, 동작 방식, 문제 해결, 포함된 프로그램의 라이선스 |

다운로드한 파일은 프로그램 폴더에 저장됩니다. Windows는 `web/`의 상위 폴더(`yt-dlp.exe`가 있는 곳), Mac은 `mac/` 폴더입니다. 이 폴더가 yt-dlp의 작업 폴더입니다.

## yt-dlp 옵션

| | Windows (`server.ps1`의 `$modes`) | Mac (`server.py`의 `MODES`) |
|---|---|---|
| MP4 | `-vU -f bestvideo+bestaudio --merge-output-format mp4` | 같음 |
| MP3 | `-vU -x --audio-format mp3` | 같음 |
| 공통 | `--no-playlist --encoding utf-8` | `--no-playlist` |

- `--encoding utf-8`(Windows만): 이 옵션이 없으면 한글 제목이 로그에서 cp949로 깨집니다.
- `--no-playlist`: 재생목록 안에서 복사한 `watch?v=...&list=...` 주소는 그 영상 하나만 받습니다. `/playlist?list=...` 주소에는 영향이 없어 목록 전체를 받습니다.
- Mac은 Homebrew로 설치한 yt-dlp가 스스로 업데이트하지 않으므로 `-vU` 대신 `-v`를 씁니다. `mac/` 폴더에 `yt-dlp_macos` 파일이 있으면 그 파일을 `-vU`로 실행합니다.
- MP4 합치기와 MP3 변환에는 ffmpeg가 필요합니다. Windows는 `ffmpeg.exe`·`ffprobe.exe`를 `yt-dlp.exe`와 같은 폴더에 두었습니다(원본은 이 PC의 `C:\ffmpeg\bin`, gyan.dev essentials 빌드). Windows는 실행 파일과 같은 폴더를 PATH보다 먼저 찾으므로, 폴더만 복사하면 다른 PC에서도 설치 없이 동작합니다. `yt-dlp -v`의 `exe versions:` 줄에 ffmpeg가 나오면 찾은 것입니다.
- PATH 정리: yt-dlp는 시작할 때 PATH의 모든 폴더에서 JS 런타임(deno, node 등)을 찾습니다. 이때 접근할 수 없는 네트워크 경로가 있으면 `OSError: [WinError 1326]` Traceback을 내고 다운로드 전에 종료됩니다. 실제 사례는 WSL 배포판을 지운 뒤 시스템 PATH에 남은 `\\wsl.localhost\Ubuntu\...`였습니다. 그래서 두 서버 모두 시작할 때 PATH에서 `\\`로 시작하는 항목을 빼고, yt-dlp는 정리된 PATH를 물려받습니다(`server.ps1` 위쪽, `server.py`의 Homebrew PATH 처리 바로 아래).

## 재생목록

- yt-dlp가 재생목록 주소에서 목록을 직접 읽어 영상을 하나씩 차례로 받습니다. 공유 버튼으로 각 영상 주소를 따로 구할 필요는 없습니다.
- `/status`의 `playlist`(`{title, index, total, errors, finished}`)는 yt-dlp 출력에서 계산합니다. 재생목록이 아니면 `null`입니다.
  - stdout: `Downloading playlist: <제목>`, `Downloading item N of M`, `Finished downloading playlist`
  - stderr: `ERROR:`로 시작하는 줄의 개수 = 실패한 영상 수
- 받을 수 없는 영상(비공개·삭제 등)은 건너뛰고 계속 받습니다. 이 경우 끝나고 나면 종료 코드가 1이 되므로, 화면에는 "재생목록 완료 (N개 중 K개 실패)"로 표시합니다.
- 진행 중에는 "재생목록 다운로드 중... (3/47)"로 표시합니다. 중지 버튼은 남은 영상까지 모두 멈춥니다.

## 서버 동작 (Windows와 Mac 공통)

- `localhost:8765`에서만 대기합니다. 외부에서는 접속할 수 없습니다.
- 엔드포인트
  - `GET /`: index.html. 요청할 때마다 파일을 새로 읽으므로 HTML만 고쳤다면 서버를 재시작하지 않고 새로고침만 하면 됩니다.
  - `GET /status`: `{running, exitCode, job, playlist, log}`(Mac은 `folder` 추가). 로그는 마지막 200줄.
  - `POST /run`: `{url, mode}`. 다운로드가 진행 중이면 409, 주소가 잘못됐으면 400.
  - `POST /stop`: yt-dlp와 하위 프로세스(ffmpeg)를 함께 종료. Windows는 `taskkill /T /F`, Mac은 프로세스 그룹에 SIGTERM.
  - `GET /events`: 페이지가 열려 있는지 감지하는 연결(아래 참고).
- 다운로드는 한 번에 하나만 실행됩니다.
- 로그는 임시 폴더의 `yt-web-out.log`(stdout)와 `yt-web-err.log`(stderr)에 기록됩니다. 화면에는 stderr 다음에 stdout을 이어서 보여주므로 실제 출력 순서와 다를 수 있습니다(알려진 한계).
- 화면의 저장 폴더 안내:
  - Windows: `index.html`의 `{{ROOT}}`를 서버가 `GET /`에서 실제 경로로 바꿔 넣습니다.
  - Mac: `/status`의 `folder` 값을 페이지가 `#folder`에 채웁니다.
  - 둘 다 폴더를 옮겨도 표시가 자동으로 맞습니다.

### 보안

- `POST /run`과 `POST /stop`은 `Content-Type: application/json`일 때만 받습니다. 이렇게 하면 브라우저가 CORS 사전 요청을 보내야 하는데 서버가 응답하지 않으므로, 다른 웹사이트가 몰래 다운로드를 실행할 수 없습니다.
- `Host` 헤더 검사로 DNS 리바인딩을 막습니다. Windows는 HttpListener의 `http://localhost:포트/` 접두사가 이 검사를 하고, Mac은 `server.py`가 직접 검사합니다(`localhost`, `127.0.0.1`만 허용).
- URL은 `^https?://[^\s"]+$`인지 검사합니다.
  - Windows: 따옴표로 감싸서 `Start-Process`에 넘깁니다. cmd를 거치지 않으므로 `&`가 들어 있어도 안전합니다.
  - Mac: 인자 목록으로 `subprocess.Popen`에 넘깁니다(셸을 거치지 않음).

### 페이지를 닫으면 자동 종료

- 페이지는 `EventSource('/events')` 연결을 열어 둡니다. 서버는 1초마다 각 연결에 `: ping`을 써 보고, 쓰기가 실패하면 그 페이지가 닫힌 것으로 봅니다.
- 열린 페이지가 하나도 없고 다운로드도 진행 중이 아닌 상태가 3초 이어지면 종료 코드 0으로 끝납니다. 3초는 새로고침한 페이지가 다시 연결할 시간입니다.
  - `web.bat`은 종료 코드가 0이면 그대로 닫히고, 오류(1)일 때만 `pause`로 창을 남깁니다.
  - `web.command`는 오류일 때 키 입력을 기다리고, 정상 종료면 osascript로 자기 터미널 창을 닫습니다.
- 다운로드 중에 페이지를 닫으면 다운로드가 끝날 때까지 기다렸다가 종료합니다(이 경로는 아직 실제로 테스트하지 않음).
- 처음에는 `pagehide`에서 `fetch(keepalive)`로 종료 신호(`/bye`)를 보내는 방식을 썼습니다. 그런데 탭을 닫을 때 이 신호가 오지 않는 경우가 있었습니다. 하트비트 방식은 백그라운드 탭의 타이머가 1분에 한 번으로 느려져서 쓰지 않았습니다. 그래서 연결을 계속 열어 두는 방식으로 바꿨습니다.

## 개발할 때 참고

### 파일 인코딩과 git

- `server.ps1`은 ASCII만 쓰세요. PowerShell 5.1은 BOM 없는 UTF-8 파일의 한글을 깨뜨립니다. 한글은 `index.html`(UTF-8)에만 넣습니다.
- `web.bat`도 ASCII로 저장합니다(`Set-Content -Encoding ASCII`).
- 이 PC의 git은 `core.autocrlf=true`입니다. `.gitattributes`로 `*.command`, `*.py`, `*.sh`는 LF, `*.bat`는 CRLF로 고정했습니다. Mac 스크립트가 CRLF가 되면 bash가 `\r` 때문에 실행하지 못합니다.
- `mac/web.command`와 `mac/web/server.py`는 git에 실행 권한(100755)으로 기록되어 있습니다. 새 실행 파일을 추가하면 `git update-index --chmod=+x <파일>`로 권한을 기록하세요.
- `yt-dlp.exe`(약 24MB)는 git에 넣었습니다. `-U`로 업데이트되면 `git status`에 변경으로 나오는데, 필요할 때만 커밋하세요.
- `ffmpeg.exe`, `ffprobe.exe`(각 약 80MB)도 git에 넣었습니다. GitHub의 파일 한도는 100MB이고, 50MB가 넘으면 푸시할 때 경고가 나옵니다.
- `.gitignore`로 제외하는 것: `mac/yt-dlp_macos`(크고 자동 업데이트됨), 받은 미디어 파일, `__pycache__/`, `YT-mac.zip`.

### Mac으로 옮기기

- 폴더를 그냥 복사하면 안 됩니다. Windows 파일시스템에는 실행 권한이 없어서 Mac에서 "적절한 접근 권한이 없기 때문에 실행될 수 없습니다" 오류가 납니다. 이미 복사했다면 Mac에서 `chmod +x web.command`로 해결합니다.
- 대신 git에서 zip을 만들어 보냅니다. git에 기록된 실행 권한(755)이 zip에 들어가고, Finder에서 압축을 풀면 그대로 살아 있습니다.
  - 커밋된 내용으로: `git -c core.autocrlf=false archive --format=zip --prefix=YT-mac/ -o YT-mac.zip HEAD:mac`
  - 커밋하지 않은 변경까지 넣으려면 `HEAD` 대신 `$(git stash create)`를 씁니다(변경이 없으면 빈 값이므로 `HEAD`를 쓰세요).
- `-c core.autocrlf=false`를 빼면 안 됩니다. 하위 트리(`HEAD:mac`)를 묶을 때는 루트 `.gitattributes`가 적용되지 않아서 `web.command`가 CRLF로 바뀝니다.
- 인터넷·메신저·AirDrop으로 보낸 zip은 격리 속성(`com.apple.quarantine`)이 붙어, 서명 없는 `web.command`를 Gatekeeper가 막습니다("확인되지 않은 개발자"). 서명·공증에는 유료 Apple 개발자 계정이 필요하므로 하지 않고, 사용자가 처음 한 번 허용하게 안내합니다(`mac/README.md` 4번: 우클릭 열기 / 시스템 설정의 "그래도 열기" / `xattr -cr <폴더>`). USB로 옮기면 보통 격리 속성이 붙지 않습니다.
- 만든 뒤 Python `zipfile`로 `web.command`의 권한(`external_attr >> 16`이 `0o755`)과 LF 여부를 확인하세요.

### 테스트

- 테스트용 환경변수(두 서버 공통):
  - `YT_WEB_PORT`: 포트를 바꿉니다. 사용자가 8765에서 서버를 띄워 둔 상태라면 다른 포트(예: 8768)로 테스트하세요. Windows 서버를 같은 포트로 두 번 실행하면 "conflicts with an existing registration" 오류가 납니다.
  - `YT_WEB_NO_BROWSER=1`: 브라우저를 자동으로 열지 않습니다.
  - `YT_DLP`(Mac 서버만): 쓸 yt-dlp 경로를 지정합니다.
- 서버를 띄운 뒤 `/events` 연결을 하나 열어 두지 않으면, 페이지가 없다고 판단해 3초 뒤 종료될 수 있습니다.
- Mac 서버는 이 Windows PC에서도 시험할 수 있습니다: `YT_DLP=D:\...\yt-dlp.exe`로 지정하고 `C:\ProgramData\Anaconda3\python.exe mac\web\server.py`로 실행합니다(중지는 `taskkill` 경로를 탐). 끝나면 생긴 `mac/web/__pycache__`를 지우세요.
- HttpListener는 http.sys(System, PID 4)가 포트를 잡고 있습니다. 그래서 `Get-NetTCPConnection`으로 PID를 찾아 종료하는 방법은 쓸 수 없습니다. `server.ps1`을 실행 중인 powershell 프로세스를 찾아 종료하세요.
- 실제 파일이 생기지 않게 테스트하려면 존재하지 않는 주소를 쓰면 됩니다. yt-dlp가 바로 실패하고 종료 코드 1을 냅니다.
  - 영상: `https://www.youtube.com/watch?v=zzzzzzzzzz0`
  - 재생목록: `https://www.youtube.com/playlist?list=PLzzzzzzzzzzzzzzzzzzzz`
- 재생목록 진행 표시를 확인하려면 `yt-dlp -s --playlist-items 1:3 <재생목록 주소>`의 출력을 임시 폴더의 `yt-web-out.log`에 써 넣고 `/status`를 보면 됩니다(`-s`는 파일을 받지 않음).
- 로그에 나오는 "No supported JavaScript runtime" 경고는 yt-dlp 자체 경고입니다. deno 같은 JS 런타임이 없어서 일부 화질이 목록에 안 나올 수 있습니다. 웹페이지와는 관계없습니다.
