"""Temporary: how long yt-dlp takes to start, cold and kept ready (its options arrive on stdin)."""
import os, shlex, subprocess, sys, threading, time, glob
sys.stdout.reconfigure(encoding="utf-8", errors="replace")
name = sys.argv[1]; here = os.getcwd()
open("www/v.mp4", "wb").write(os.urandom(6_000_000))
sys.path.insert(0, os.path.join(here, "..", "windows", "scripts"))
srv = subprocess.Popen([sys.executable, os.path.join(here, "..", "windows", "scripts", "test-server.py"), "www", "8099"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(1.5)
base = ["--ignore-config", "--no-plugin-dirs", "--no-warnings"]
url = "http://127.0.0.1:8099/v.mp4"
tmp = os.path.join(here, "own-temp"); os.makedirs(tmp, exist_ok=True)
env = dict(os.environ, TMP=tmp, TEMP=tmp, TMPDIR=tmp, PYTHONUTF8="1")
def conf(args, n):
    with open(n, "w", encoding="utf-8") as f: f.write("# coding: utf-8\n" + "\n".join(shlex.quote(a) for a in args) + "\n")
for kind in ("one", "dir"):
    exe = os.path.join(here, kind, name)
    ts = []
    for _ in range(5):
        t = time.time(); subprocess.run([exe, "--version"], stdout=subprocess.DEVNULL, env=env); ts.append(round(time.time() - t, 2))
    print(kind, "--version", ts, flush=True)
    t = time.time(); r = subprocess.run([exe, *base, "-J", url], capture_output=True, env=env); print(kind, "cold -J", round(time.time() - t, 2), r.returncode, len(r.stdout), flush=True)
    for n in range(2):
        out = os.path.join(here, "папка Видео " + kind + str(n))
        conf(["-P", out, "-o", "имя %(title)s.%(ext)s", "--print", "after_move:%(filepath)s", url], "run.conf")
        p = subprocess.Popen([exe, *base, "--config-locations", "-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        time.sleep(8)
        if sys.platform == "darwin": print(subprocess.run("ps -axo pid,ppid,rss,comm | grep -i yt-dlp | grep -v grep", shell=True, capture_output=True, text=True).stdout)
        else: print(subprocess.run(["tasklist", "/fi", "imagename eq " + name], capture_output=True, text=True, errors="replace").stdout)
        t = time.time(); o, e = p.communicate(b"--config-locations run.conf\n")
        print(kind, "ready: whole download", round(time.time() - t, 2), p.returncode, o.decode("utf-8", "replace").strip()[-90:], e.decode("utf-8", "replace")[-160:], "saved:", os.path.isdir(out) and os.listdir(out), flush=True)
    p = subprocess.Popen([exe, *base, "--config-locations", "-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env); time.sleep(6)
    p.kill(); time.sleep(1.5); print(kind, "left in temp after a kill:", os.listdir(tmp), flush=True)
srv.kill()
