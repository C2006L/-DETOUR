#!/usr/bin/env python3
"""V1.1.1 Web 真实浏览器验收：通过 CDP 控制 Chrome/Edge。
收集控制台消息、页面错误、加载耗时，并在指定时机截图。
"""
import argparse, base64, json, os, subprocess, sys, time
import urllib.request

import websocket

CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"


def http_json(url, timeout=10):
    with urllib.request.urlopen(url, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))


class CDP:
    def __init__(self, ws):
        self.ws = ws
        self.id = 0
        self.events = []

    def send(self, method, params=None, timeout=30):
        self.id += 1
        mid = self.id
        self.ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                raw = self.ws.recv()
            except Exception:
                return None
            msg = json.loads(raw)
            if "method" in msg and "id" not in msg:
                self.events.append(msg)
                continue
            if msg.get("id") == mid:
                if "error" in msg:
                    raise RuntimeError("%s: %s" % (method, msg["error"]))
                return msg.get("result")
        return None

    def eval(self, expr, await_promise=False):
        r = self.send("Runtime.evaluate", {
            "expression": expr, "returnByValue": True,
            "awaitPromise": await_promise,
        })
        if not r:
            return None
        return r.get("result", {}).get("value")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:18231/index.html")
    ap.add_argument("--out", required=True)
    ap.add_argument("--browser", choices=["chrome", "edge"], default="chrome")
    ap.add_argument("--seconds", type=float, default=22.0)
    ap.add_argument("--port", type=int, default=9333)
    ap.add_argument("--want-storage", action="store_true")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    exe = CHROME if args.browser == "chrome" else EDGE
    profile = os.path.join(args.out, "profile_" + args.browser)
    os.makedirs(profile, exist_ok=True)
    # 软件 WebGL：Godot Web 导出需要 WebGL2；headless 环境用 SwiftShader。
    cmd = [
        exe, "--headless=new", "--disable-gpu-sandbox", "--no-first-run",
        "--no-default-browser-check", "--disable-features=Translate",
        "--enable-unsafe-swiftshader", "--use-gl=angle", "--use-angle=swiftshader",
        "--window-size=1280,720", "--hide-scrollbars", "--mute-audio",
        "--remote-debugging-port=%d" % args.port,
        "--user-data-dir=%s" % profile,
        "about:blank",
    ]
    t0 = time.time()
    proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    ws = None
    for _ in range(60):
        try:
            tabs = http_json("http://127.0.0.1:%d/json/list" % args.port, timeout=2)
            for t in tabs:
                if t.get("type") == "page":
                    ws = websocket.create_connection(t["webSocketDebuggerUrl"], timeout=30)
                    break
            if ws:
                break
        except Exception:
            pass
        time.sleep(0.25)
    if not ws:
        print("FAIL cannot attach CDP")
        proc.terminate()
        sys.exit(1)

    cdp = CDP(ws)
    cdp.send("Page.enable")
    cdp.send("Runtime.enable")
    cdp.send("Log.enable")
    cdp.send("Network.enable")
    cdp.send("Page.navigate", {"url": args.url})

    deadline = time.time() + args.seconds
    shots = []
    next_shot = 3.0
    last_progress = -1
    while time.time() < deadline:
        time.sleep(0.3)
        elapsed = time.time() - t0
        if elapsed >= next_shot:
            try:
                png = cdp.send("Page.captureScreenshot", {"format": "png"}, timeout=15)
                if png and "data" in png:
                    p = os.path.join(args.out, "shot_%04d.png" % int(elapsed))
                    with open(p, "wb") as f:
                        f.write(base64.b64decode(png["data"]))
                    shots.append(p)
            except Exception as e:
                print("screenshot err", e)
            next_shot += 4.0
        prog = cdp.eval("window.__status || (window.Godot && window.Godot.progress) || 0")
        if isinstance(prog, (int, float)) and prog >= 0 and prog != last_progress:
            last_progress = prog

    # 最后一帧高分辨率截图
    try:
        png = cdp.send("Page.captureScreenshot", {"format": "png"}, timeout=15)
        if png and "data" in png:
            with open(os.path.join(args.out, "final.png"), "wb") as f:
                f.write(base64.b64decode(png["data"]))
    except Exception as e:
        print("final shot err", e)

    console = []
    errors = []
    for ev in cdp.events:
        m = ev.get("method", "")
        p = ev.get("params", {})
        if m == "Runtime.consoleAPICalled":
            typ = p.get("type", "log")
            text = " ".join(str(a.get("value", a.get("description", ""))) for a in p.get("args", []))
            console.append("[%s] %s" % (typ, text))
        elif m == "Runtime.exceptionThrown":
            d = p.get("exceptionDetails", {})
            errors.append("EXCEPTION: " + str(d.get("text", "")) + " " + str(d.get("exception", {}).get("description", "")))
        elif m == "Log.entryAdded":
            e = p.get("entry", {})
            if e.get("level") in ("error", "warning"):
                (errors if e.get("level") == "error" else console).append(
                    "LOG[%s] %s" % (e.get("level"), e.get("text", "")))

    canvas = cdp.eval("(()=>{var c=document.querySelector('canvas'); return c?{w:c.width,h:c.height,css:getComputedStyle(c).width}:null})()")
    title = cdp.eval("document.title")
    body_text = cdp.eval("document.body.innerText.slice(0,500)")
    ready = cdp.eval("document.readyState")

    report = {
        "browser": args.browser,
        "url": args.url,
        "load_seconds": round(time.time() - t0, 2),
        "title": title,
        "readyState": ready,
        "canvas": canvas,
        "body_text": body_text,
        "screenshots": [os.path.basename(s) for s in shots],
        "console": console,
        "errors": errors,
    }
    with open(os.path.join(args.out, "report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print(json.dumps(report, ensure_ascii=False, indent=2))

    ws.close()
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except Exception:
        proc.kill()


if __name__ == "__main__":
    main()
