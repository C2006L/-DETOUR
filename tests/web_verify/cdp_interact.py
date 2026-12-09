#!/usr/bin/env python3
"""V1.1.1 Web 交互验收（精确坐标版）：跳过强化->建塔->开波->暂停->倍速->结算。"""
import argparse, base64, json, os, subprocess, sys, time
import urllib.request
import websocket
CHROME = r"C:\Program Files\Google\Chrome\Application\chrome.exe"

def hj(url, t=10):
    with urllib.request.urlopen(url, timeout=t) as r: return json.loads(r.read().decode())

class C:
    def __init__(s, ws): s.ws=ws; s.id=0; s.ev=[]
    def send(s, m, p=None, t=30):
        s.id+=1; i=s.id
        s.ws.send(json.dumps({"id":i,"method":m,"params":p or {}}))
        end=time.time()+t
        while time.time()<end:
            try: msg=json.loads(s.ws.recv())
            except Exception: return None
            if "method" in msg and "id" not in msg: s.ev.append(msg); continue
            if msg.get("id")==i:
                if "error" in msg: raise RuntimeError(str(msg["error"]))
                return msg.get("result")
        return None
    def ev_(s, e):
        r=s.send("Runtime.evaluate",{"expression":e,"returnByValue":True})
        return r.get("result",{}).get("value") if r else None

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("--out",required=True); ap.add_argument("--url",default="http://127.0.0.1:18231/index.html"); ap.add_argument("--port",type=int,default=9555)
    a=ap.parse_args(); os.makedirs(a.out,exist_ok=True)
    proc=subprocess.Popen([CHROME,"--headless=new","--no-first-run","--no-default-browser-check","--enable-unsafe-swiftshader","--use-gl=angle","--use-angle=swiftshader","--window-size=1280,720","--hide-scrollbars","--mute-audio","--remote-debugging-port=%d"%a.port,"--user-data-dir=%s"%os.path.join(a.out,"profile"),"about:blank"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    ws=None
    for _ in range(60):
        try:
            for t in hj("http://127.0.0.1:%d/json/list"%a.port,2):
                if t.get("type")=="page": ws=websocket.create_connection(t["webSocketDebuggerUrl"],timeout=30); break
            if ws: break
        except Exception: pass
        time.sleep(0.25)
    if not ws: print("FAIL CDP"); sys.exit(1)
    c=C(ws)
    for m in ("Page.enable","Runtime.enable","Log.enable","Network.enable"): c.send(m)
    c.send("Page.navigate",{"url":a.url})
    def shot(n):
        r=c.send("Page.captureScreenshot",{"format":"png"})
        if r and "data" in r:
            p=os.path.join(a.out,n+".png"); open(p,"wb").write(base64.b64decode(r["data"])); return p
    def click(x,y):
        for t in ("mousePressed","mouseReleased"):
            c.send("Input.dispatchMouseEvent",{"type":t,"x":x,"y":y,"button":"left","clickCount":1})
            time.sleep(0.1)
    def key(k,code,vk):
        c.send("Input.dispatchKeyEvent",{"type":"keyDown","key":k,"code":code,"windowsVirtualKeyCode":vk})
        c.send("Input.dispatchKeyEvent",{"type":"keyUp","key":k,"code":code,"windowsVirtualKeyCode":vk})
    def wl(sec): time.sleep(sec)

    wl(14); c.send("Input.dispatchMouseEvent",{"type":"mouseMoved","x":629,"y":400})
    key("Enter","Enter",13); wl(6); shot("01_in_game")

    # 跳过强化（截图坐标约 629,217）
    click(629,217); wl(1.0); shot("02_boost_skipped")

    # 建机枪塔：先点建造栏按钮(118,577)，再点地图平台
    click(118,577); wl(0.5)
    click(560,300); wl(0.5); shot("03_tower_built")

    # 开波（右下橙色 1030,577）
    click(1030,577); wl(2); shot("04_wave_started")
    wl(6); shot("05_battle")

    # 暂停（1140,577）
    click(1140,577); wl(0.5); shot("06_paused")
    click(1140,577); wl(0.5)

    # 倍速切换（1215,577）点几次
    click(1215,577); wl(0.3); click(1215,577); wl(0.5); shot("07_speed")

    # 等待波次推进（2x），观察多敌/多塔
    wl(12); shot("08_later_wave")

    console,errors=[],[]
    for e in c.ev:
        m=e.get("method",""); p=e.get("params",{})
        if m=="Runtime.consoleAPICalled":
            txt=" ".join(str(x.get("value",x.get("description",""))) for x in p.get("args",[]))
            console.append("[%s] %s"%(p.get("type","log"),txt))
        elif m=="Runtime.exceptionThrown":
            d=p.get("exceptionDetails",{}); errors.append("EXCEPTION: "+str(d.get("text",""))+" "+str(d.get("exception",{}).get("description","")))
        elif m=="Log.entryAdded":
            en=p.get("entry",{})
            if en.get("level") in ("error","warning"):
                (errors if en.get("level")=="error" else console.append("LOG[%s] %s"%(en.get("level"),en.get("text","")))) if en.get("level")=="error" else console.append("LOG[%s] %s"%(en.get("level"),en.get("text","")))

    # 采样帧率：用 requestAnimationFrame 计数 2 秒
    c.ev_("window.__fc=0;(function f(){window.__fc++;requestAnimationFrame(f)})()")
    wl(2)
    fps=c.ev_("window.__fc/2")
    res={"actions":["start","skip boost","build mg tower","start wave","pause/resume","speed x2","wait"],"console":console,"errors":errors,"fps_sample":fps}
    open(os.path.join(a.out,"report.json"),"w",encoding="utf-8").write(json.dumps(res,ensure_ascii=False,indent=2))
    print(json.dumps(res,ensure_ascii=False,indent=2))
    ws.close(); proc.terminate()
    try: proc.wait(timeout=5)
    except: proc.kill()
if __name__=="__main__": main()
