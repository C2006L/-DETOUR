#!/usr/bin/env python3
"""V1.1.1 性能采集：加载时间 / 资源耗时 / 内存 / 帧率。
帧率在 headless SwiftShader 软件渲染下采集，仅反映软渲染上限，不代表真实 GPU。
"""
import argparse, json, os, subprocess, sys, time
import urllib.request
import websocket
CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"

def hj(url,t=10):
    with urllib.request.urlopen(url,timeout=t) as r: return json.loads(r.read().decode())

class C:
    def __init__(s,ws): s.ws=ws; s.id=0; s.events=[]
    def send(s,m,p=None,t=30):
        s.id+=1;i=s.id
        s.ws.send(json.dumps({"id":i,"method":m,"params":p or {}}))
        end=time.time()+t
        while time.time()<end:
            try: msg=json.loads(s.ws.recv())
            except Exception: return None
            if "method" in msg and "id" not in msg: s.events.append(msg);continue
            if msg.get("id")==i:
                if "error" in msg: raise RuntimeError(str(msg["error"]))
                return msg.get("result")
        return None
    def ev(s,e):
        r=s.send("Runtime.evaluate",{"expression":e,"returnByValue":True})
        return r.get("result",{}).get("value") if r else None

def main():
    ap=argparse.ArgumentParser();ap.add_argument("--url",default="http://127.0.0.1:18231/index.html");ap.add_argument("--out",required=True);ap.add_argument("--port",type=int,default=9666)
    a=ap.parse_args();os.makedirs(a.out,exist_ok=True)
    t0=time.time()
    proc=subprocess.Popen([CHROME,"--headless=new","--no-first-run","--no-default-browser-check","--enable-unsafe-swiftshader","--use-gl=angle","--use-angle=swiftshader","--window-size=1280,720","--hide-scrollbars","--mute-audio","--remote-debugging-port=%d"%a.port,"--user-data-dir=%s"%os.path.join(a.out,"profile"),"about:blank"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    ws=None
    for _ in range(60):
        try:
            for t in hj("http://127.0.0.1:%d/json/list"%a.port,2):
                if t.get("type")=="page": ws=websocket.create_connection(t["webSocketDebuggerUrl"],timeout=30);break
            if ws:break
        except Exception: pass
        time.sleep(0.25)
    if not ws: print("FAIL CDP");sys.exit(1)
    c=C(ws)
    for m in ("Page.enable","Runtime.enable","Network.enable"):c.send(m)
    nav_start=time.time()
    c.send("Page.navigate",{"url":a.url})

    # 轮询直到 Godot 引擎日志出现（WASM 启动完成标记）
    booted_at=None
    for _ in range(120):
        time.sleep(0.25)
        txt=c.ev("document.title")
        for e in c.events:
            if e.get("method")=="Runtime.consoleAPICalled":
                s=" ".join(str(x.get("value","")) for x in e.get("params",{}).get("args",[]))
                if "Godot Engine" in s and booted_at is None:
                    booted_at=time.time()
        if booted_at and time.time()-nav_start>12: break
    total_load=(booted_at-nav_start) if booted_at else (time.time()-nav_start)

    # 资源计时（Navigation + Resource Timing）
    timings=c.ev("(()=>{var n=performance.getEntriesByType('navigation')[0]||{};var r=performance.getEntriesByType('resource').map(x=>({name:x.name.split('/').pop(),dur:Math.round(x.duration),size:x.transferSize,type:x.initiatorType}));return {domContentLoaded:Math.round(n.domContentLoadedEventEnd||0),loadEvent:Math.round(n.loadEventEnd||0),resources:r}})()")

    # 内存
    mem=c.ev("performance.memory?{used:Math.round(performance.memory.usedJSHeapSize/1048576),total:Math.round(performance.memory.totalJSHeapSize/1048576),limit:Math.round(performance.memory.jsHeapSizeLimit/1048576)}:null")

    # 帧率：纯 rAF 计数 5 秒（不截图，避免 ReadPixels stall）
    c.ev("window.__f=0;(function f(){window.__f++;requestAnimationFrame(f)})()")
    time.sleep(5)
    frames=c.ev("window.__f")
    fps=round(frames/5.0,1) if frames else None

    # 进入游戏后再采样一次战斗帧率
    c.send("Input.dispatchMouseEvent",{"type":"mouseMoved","x":629,"y":400})
    c.send("Input.dispatchKeyEvent",{"type":"keyDown","key":"Enter","code":"Enter","windowsVirtualKeyCode":13})
    c.send("Input.dispatchKeyEvent",{"type":"keyUp","key":"Enter","code":"Enter","windowsVirtualKeyCode":13})
    time.sleep(6)
    c.ev("window.__f2=0;(function f(){window.__f2++;requestAnimationFrame(f)})()")
    time.sleep(5)
    frames2=c.ev("window.__f2")
    fps2=round(frames2/5.0,1) if frames2 else None

    res={
      "environment":"Chrome headless=new, SwiftShader software WebGL2 (--enable-unsafe-swiftshader, --use-angle=swiftshader), 1280x720 window, audio muted",
      "wasm_boot_seconds": round(total_load,2),
      "godot_boot_detected": booted_at is not None,
      "page_timings_ms": timings,
      "js_heap_mb": mem,
      "menu_fps_software": fps,
      "battle_fps_software": fps2,
      "note":"FPS 为 headless 软件渲染值，受 SwiftShader 与无 GPU 加速限制，不代表真实 GPU 帧率；真实 GPU 帧率需在有硬件加速的浏览器中人工确认。"
    }
    open(os.path.join(a.out,"perf.json"),"w",encoding="utf-8").write(json.dumps(res,ensure_ascii=False,indent=2))
    print(json.dumps(res,ensure_ascii=False,indent=2))
    ws.close();proc.terminate()
    try:proc.wait(timeout=5)
    except:proc.kill()
if __name__=="__main__":main()
