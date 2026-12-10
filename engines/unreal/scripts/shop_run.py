"""Runs a script's steps over the editor's frames, and says how it ended.

The editor keeps drawing while a level loads, shaders compile and a picture is written, so work that needs
frames to pass is written as a generator: `yield 30` waits thirty frames. When the steps end (or one fails)
the outcome is written to $SHOP_OUT/status ("ok" or "failed") and the editor closes: shop.sh reads it.
(-ExecutePythonScript would close the editor as soon as the script returns, before any frame: hence this.)
"""
import os
import time
import traceback

import unreal

OUT = os.environ.get("SHOP_OUT") or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".work", "out")
os.makedirs(OUT, exist_ok=True)
_T0 = time.time()


def log(message):
    line = "[%6.1fs] %s" % (time.time() - _T0, message)
    with open(os.path.join(OUT, "run.log"), "a", encoding="utf-8") as fh:
        fh.write(line + "\n")
    unreal.log("SHOPKIT " + line)


def run(steps, name):
    with open(os.path.join(OUT, "run.log"), "a", encoding="utf-8") as fh:
        fh.write("\n== %s, %s\n" % (name, time.strftime("%Y-%m-%d %H:%M:%S")))
    state = {"wait": 5, "done": False, "it": steps()}

    def finish(status):
        state["done"] = True
        with open(os.path.join(OUT, "status"), "w", encoding="utf-8") as fh:
            fh.write(status)
        log("%s: %s" % (name, status))
        unreal.SystemLibrary.quit_editor()

    def tick(_dt):
        if state["done"]:
            return
        if state["wait"] > 0:
            state["wait"] -= 1
            return
        try:
            state["wait"] = int(next(state["it"]) or 0)
        except StopIteration:
            finish("ok")
        except Exception:  # noqa: BLE001  (whatever went wrong, say it and close: nobody watches this window)
            log(traceback.format_exc())
            finish("failed")

    unreal.register_slate_post_tick_callback(tick)
