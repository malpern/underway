"""Process-per-letter test adapter. Never installed. Run only from HandoffIntegrationTests."""
import contextlib
import datetime
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import time
import uuid

os.umask(0o077)
base = Path.cwd().resolve()
assert base == Path.home().resolve() and (base/".test").read_text() == base.name
os.environ["HOME"] = str(base)
helper = Path("/Applications/Little Herd.app/Contents/Resources/Placement/herd-isolated")
h = runpy.run_path(str(helper))["coordinate"].__globals__
request = json.load(sys.stdin)
key = os.environ["TEST_SAMPLE_ID"]
assert request["session"] == ("" if request["action"] == "conversations" else key)
source, run = key.split(":demo-")
assert str(uuid.UUID(run)) == run and source in ("claude", "codex")
target = "codex" if source == "claude" else "claude"
name, _, files = h["SAMPLES"][source]
demo = h["rehearsal_base"]()
root = demo/run/name
if request["action"] == "scan" and not root.exists():
    root.mkdir(parents=True)
    def git(*args):
        subprocess.run(["/usr/bin/git","-c","core.hooksPath=/dev/null","-c","user.name=Example",
                        "-c","user.email=test@example.invalid",*args], cwd=root, check=True,
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
    git("init","-qb","main")
    for file, text in files.items():
        (root/file).write_text(text.split("# Pending")[0])
    git("add","--",*files)
    git("commit","-qm","Sample")
    for file, text in files.items():
        (root/file).write_text(text)
    h["atomic"](demo/"current.json",dict(run=run,started=int(time.time())))
    (base/"config").write_text('{"role":"mini"}')
assert root.resolve()==root and root.is_relative_to(base)
stamp = json.loads((demo/"current.json").read_text())["started"]
def iso(t):
    return datetime.datetime.fromtimestamp(t,datetime.timezone.utc).isoformat()
session = dict(id=key,state="waiting",helpers=0,workingDirectory=str(root),updatedAt=iso(stamp))
ident = ("fixture@example.invalid", run, "personal")
h["api"]["H"].update(CONFIG=base/"config",profiles=lambda:{})
h["api"]["automatic_setting"] = lambda _:dict(enabled=True)
h.update(home=base,vault=base/"vault",signed_parent=os.getppid,
         local_sessions=lambda:[session],client=lambda *_:contextlib.nullcontext(None),
         claude_account=lambda _:ident,plan_usage=lambda *_:dict(five_hour=dict(utilization=20,resets_at=iso(stamp+7200))))
factor = 1000 if source=="claude" else 60
unit, arg, old = ("grams","kg",100) if source=="claude" else ("minutes","hours",10)
file, test = files
summary = f"Updated both files to use {factor}."
turns = iter([dict(read=[file,test]),dict(edits=[
    dict(file=file,old=f"return {arg} * {old}",new=f"return {arg} * {factor}"),
    dict(file=test,old=files[test].strip(),new=files[test].strip()+f"\nassert {unit}(3) == {3*factor}")]),
    dict(done=summary), dict(verified=summary)])

def answer(provider,prompt):
    assert provider==target
    if request["action"]=="respond":
        assert summary in prompt and "How about three?" in prompt
        return str(3*factor)
    assert request["action"]=="takeover" and request["stopped"] is True
    return json.dumps(next(turns))

class Codex:
    email = ident[0]
    quota = dict(ordinaryUsageAllowed=True,rateLimits=dict(primary=dict(usedPercent=10,resetsAt=stamp+7200)))
    def __init__(self,*_): pass
    def account(self,*_): return ident
    def run(self,work,account,prompt,*_): return answer("codex",prompt)

h.update(Codex=Codex,claude_run=lambda work,account,prompt,*_:answer("claude",prompt))
result = h["coordinate"](request,str(root))
if request["action"]=="takeover":
    assert result["finished"] and set(result["changed"])==set(files)
    assert (root/file).read_text()==files[file].replace(f"* {old}", f"* {factor}")
    assert (root/test).read_text().strip()==files[test].strip()+f"\nassert {unit}(3) == {3*factor}"
print(json.dumps(result))
