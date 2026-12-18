#!/usr/bin/env python3
"""End to end on the installed app: a scratch Terminal window plays a Claude session.

python3 tests/live.py    opens one scratch window and closes it after.
Checks that a waiting window turns white, `placard next` brings it forward, its own
color comes back after the answer, arranging a project can be undone, and a killed Placard still gives the color back.
Run it while nobody is typing: it moves the front window for a moment.
"""
import json, os, signal, subprocess, sys, time

HOME = os.path.expanduser("~")
WHITE = [65535] * 3
fails = 0


def osa(src):
    return subprocess.run(["osascript", "-e", f'tell application "Terminal"\n{src}\nend tell'], capture_output=True, text=True).stdout.strip()


def bg(win):
    return [int(x) for x in osa(f"get background color of selected tab of window id {win}").split(",")]


def ink(win):
    return [int(x) for x in osa(f"get normal text color of selected tab of window id {win}").split(",")]


def near(a, b):
    return max(abs(x - y) for x, y in zip(a, b)) < 900


def wait(what, test, limit):
    global fails
    t = time.time()
    while time.time() - t < limit:
        if test():
            print(f"ok   {what} ({time.time() - t:.1f} s)")
            return
        time.sleep(0.1)
    fails += 1
    print(f"FAIL {what}: not within {limit} s")


front = osa("get id of front window")
osa('do script "exec sleep 600"')
win = osa("get id of front window")
assert win != front, "no scratch window"
time.sleep(1.5)
tty = osa(f"get tty of selected tab of window id {win}").replace("/dev/", "")
pid = int(subprocess.run(["ps", "-t", tty, "-o", "pid=,comm="], capture_output=True, text=True).stdout.strip().splitlines()[-1].split()[0])
own, letters = bg(win), ink(win)
path = f"{HOME}/.claude/sessions/{pid}.json"


def status(s, reason="permission prompt"):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"pid": pid, "sessionId": "placard-live-test", "cwd": HOME, "kind": "interactive", "name": "placard-7e",
                   "nameSource": "derived", "status": s, "waitingFor": reason, "statusUpdatedAt": int(time.time() * 1000)}, f)
    os.replace(tmp, path)


try:
    osa(f"set index of window id {front} to 1")
    time.sleep(0.5)
    assert osa("get id of front window") == front, "scratch window still in front"
    title = lambda: osa(f"get name of window id {win}")
    subprocess.run(["open", "-g", f"placard://rename?window={win}&name=Live%20%22test%22"])
    wait("rename shows in the title bar", lambda: title() == 'Live "test"', 4)
    subprocess.run(["open", "-g", f"placard://rename?window={win}&name="])
    wait("empty name gives the title back", lambda: "Live" not in title(), 4)
    status("waiting", "dialog open")
    time.sleep(4)
    wait("a menu you opened does nothing", lambda: near(bg(win), own), 1)
    status("waiting")
    wait("waiting window turns white", lambda: near(bg(win), WHITE) and near(ink(win), [0, 0, 0]), 6)
    subprocess.run(["open", "-g", "placard://next"])
    wait("next brings it forward", lambda: osa("get id of front window") == win, 4)
    osa(f"set index of window id {front} to 1")
    seen = set()

    def blinks():
        seen.add("dark" if near(bg(win), own) else "white" if near(bg(win), WHITE) else "between")
        return {"dark", "white"} <= seen

    wait("it blinks, dark and white", blinks, 15)
    turns, last, end = [], None, time.time() + 14
    while time.time() < end:
        now = near(bg(win), WHITE)
        if last is not None and now != last:
            turns.append(time.time())
        last = now
    gaps = [b - a for a, b in zip(turns, turns[1:])]
    print("     seconds between changes: " + " ".join(f"{g:.2f}" for g in gaps))
    steady = len(gaps) > 8 and all(0.75 < g < 1.25 for g in gaps)
    wait("and steadily, a second each way", lambda: steady, 1)
    p = subprocess.run(["pgrep", "-x", "Placard"], capture_output=True, text=True).stdout.strip()
    cpu = lambda: sum(float(x) * k for x, k in zip(subprocess.run(["ps", "-o", "time=", "-p", p], capture_output=True, text=True).stdout.strip().split(":"), (60, 1)))
    was = cpu()
    time.sleep(15)
    print(f"     blinking costs Placard {(cpu() - was) / 15 * 100:.1f}% of one core")
    status("busy")
    wait("own colors back after the answer", lambda: near(bg(win), own) and near(ink(win), letters), 4)
    time.sleep(2)
    wait("and stay back", lambda: near(bg(win), own) and near(ink(win), letters), 1)
    bounds = lambda: osa(f"get bounds of window id {win}")
    home = bounds()
    subprocess.run(["open", "-g", f"placard://label?window={win}&name=LiveTest"])
    subprocess.run(["open", "-g", "placard://tile?name=LiveTest"])
    wait("arrange moves the project", lambda: bounds() != home, 4)
    time.sleep(1)
    subprocess.run(["open", "-g", "placard://tile?name=LiveTest"])
    wait("arrange again puts it back", lambda: bounds() == home, 4)
    status("waiting")
    wait("white again", lambda: near(bg(win), WHITE) and near(ink(win), [0, 0, 0]), 6)
    old = subprocess.run(["pgrep", "-x", "Placard"], capture_output=True, text=True).stdout.split()
    for p in old:
        os.kill(int(p), signal.SIGKILL)
    status("busy")
    time.sleep(0.5)
    subprocess.run(["open", "-g", f"{HOME}/Applications/Placard.app"])
    wait("color back after Placard was killed", lambda: near(bg(win), own) and near(ink(win), letters), 10)
finally:
    if os.path.exists(path):
        os.remove(path)
    os.kill(pid, signal.SIGTERM)
    time.sleep(0.5)
    osa(f"close window id {win} saving no")
    osa(f"set index of window id {front} to 1")
print("all passed" if not fails else f"{fails} failed")
sys.exit(1 if fails else 0)
