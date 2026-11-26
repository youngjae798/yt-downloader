#!/bin/bash
# Double-click in Finder to start the YT downloader.
# Closing the web page stops the server and closes this Terminal window.

cd "$(dirname "$0")" || exit 1
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

pause_and_exit() {
    echo
    read -n 1 -s -r -p "Press any key to close this window."
    echo
    exit "$1"
}

if ! command -v python3 >/dev/null 2>&1; then
    echo "python3 not found. Install Homebrew, then run:  brew install yt-dlp ffmpeg"
    pause_and_exit 1
fi

# Optional standalone binary: make it runnable and clear the download quarantine.
if [ -f ./yt-dlp_macos ]; then
    chmod +x ./yt-dlp_macos
    xattr -d com.apple.quarantine ./yt-dlp_macos 2>/dev/null
fi

python3 web/server.py
code=$?
if [ "$code" -ne 0 ]; then
    pause_and_exit "$code"
fi

# Close this Terminal window once the shell has exited (so Terminal does not
# ask "terminate running process?"). Matches the window by this shell's tty.
MY_TTY="$(tty)"
(
    sleep 1
    osascript >/dev/null 2>&1 <<EOF
tell application "Terminal"
    repeat with w in windows
        repeat with t in tabs of w
            if tty of t is "$MY_TTY" then
                close w
                return
            end if
        end repeat
    end repeat
end tell
EOF
) &
disown
exit 0
