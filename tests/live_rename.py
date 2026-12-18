#!/usr/bin/env python3
"""Renames a real Claude session through the installed app, idle and then busy.

python3 tests/live_rename.py    opens one scratch window with Haiku, closes it after.
"""
import json, os, signal, subprocess, sys, time

HOME = os.path.expanduser("~")


def osa(src):
    return subprocess.run(["osascript", "-e", f'tell application "Terminal"\n{src}\nend tell'], capture_output=True, text=True).stdout.strip()


front = osa("get id of front window")
osa("do script \"exec claude --model haiku --permission-mode default --setting-sources '' --strict-mcp-config\"")
win = osa("get id of front window")
osa(f"set index of window id {front} to 1")
pid = None
while not pid:
    time.sleep(0.5)
    tty = osa(f"get tty of selected tab of window id {win}").replace("/dev/", "")
    rows = subprocess.run(["ps", "-t", tty, "-o", "pid=,comm="], capture_output=True, text=True).stdout.splitlines()
    pid = next((int(r.split()[0]) for r in rows if r.strip().endswith("claude")), None)
path, fails = f"{HOME}/.claude/sessions/{pid}.json", 0


def session():
    try:
        return json.load(open(path))
    except (OSError, ValueError):
        return {}


def wait(what, test, limit):
    global fails
    t = time.time()
    while time.time() - t < limit:
        if test():
            print(f"ok   {what} ({time.time() - t:.1f} s)")
            return
        time.sleep(0.2)
    fails += 1
    print(f"FAIL {what}: {session().get('name')}, {osa(f'get name of window id {win}')}")


try:
    wait("session starts", lambda: session().get("status") == "idle", 15)
    time.sleep(3)
    subprocess.run(["open", "-g", f"placard://rename?window={win}&name=Checkout%20%22bug%22"])
    wait("an idle session takes the name", lambda: session().get("name") == 'Checkout "bug"', 8)
    wait("and its title bar shows it", lambda: 'Checkout "bug"' in osa(f"get name of window id {win}"), 4)
    osa(f'do script "Write the numbers 1 to 250 in words, one per line. No tools." in window id {win}')
    wait("session gets busy", lambda: session().get("status") == "busy", 8)
    subprocess.run(["open", "-g", f"placard://rename?window={win}&name=After%20work"])
    time.sleep(1.5)
    print("     still busy:", session().get("status") == "busy", "| name left alone:", session().get("name") == 'Checkout "bug"')
    wait("a busy one takes it when it is done", lambda: session().get("name") == "After work", 60)
finally:
    os.kill(pid, signal.SIGTERM)
    time.sleep(0.8)
    osa(f"close window id {win} saving no")
print("all passed" if not fails else f"{fails} failed")
sys.exit(1 if fails else 0)
