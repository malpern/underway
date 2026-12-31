"""Exercise delivery with isolated homes and no network or live agent."""
import json, os, subprocess, tempfile, uuid, random
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

tool = Path(__file__).resolve().with_name('underway-feedback')

def check(provider):
    with tempfile.TemporaryDirectory() as raw:
        root = Path(raw)
        env = dict(HOME=raw, PATH='/usr/bin:/bin')
        def run(action, payload):
            return subprocess.run([tool, action], env=env, cwd=root, input=json.dumps(payload),
                                  text=True, capture_output=True, check=True).stdout
        session = str(uuid.uuid4())
        packet = dict(id=str(uuid.uuid4()), session=provider+':'+session, note="Move this label", audio="YWJj")
        payload = dict(packet=packet, image="/9j/2Q==", host="mini")
        if provider == 'codex':
            fake = root/'.local/bin/codex'
            fake.parent.mkdir(parents=True)
            fake.write_text('#!/bin/sh\nset -eu\ntest "$1" = queue && test "$2" = --thread && test "$4" = --message || exit 1\n'
                            'echo "$3" >> "$HOME/calls"\necho "Queued message '+str(uuid.uuid4())+' for thread $3."\n')
            fake.chmod(0o700)
        with ThreadPoolExecutor(2) as pool:
            list(pool.map(lambda _: run('deliver', payload), range(2)))
        folder = next(root.rglob('note.txt')).parent
        assert 'Move this label' in (folder/'note.txt').read_text()
        assert (folder/'voice.m4a').read_bytes() == b'abc'
        assert (folder/'marked.jpg').read_bytes() == b'\xff\xd8\xff\xd9'
        if provider == 'codex':
            assert (root/'calls').read_text().splitlines() == [session]
        else:
            event = dict(session_id=session, hook_event_name='PostToolUse')
            assert not run('hook', dict(event, session_id=str(uuid.uuid4())))
            assert not run('hook', dict(event, agent_id='worker'))
            context = json.loads(run('hook', event))['hookSpecificOutput']
            assert context['hookEventName'] == 'PostToolUse' and 'marked.jpg' in context['additionalContext']
            assert not run('hook', event)
            config = root/'.claude/settings.json'
            config.parent.mkdir()
            config.write_text('{"hooks":{"Stop":[{"hooks":[]}]},"other":true}')
            for _ in range(2):
                run('install-hook', {})
            result = json.loads(config.read_text())
            assert result['other'] and len(result['hooks']['Stop']) == 2
            assert result['hooks']['Stop'][0] == {'hooks':[]}

cases = ['codex', 'claude']
random.shuffle(cases)
with ThreadPoolExecutor() as pool:
    list(pool.map(check, cases))
print("Both providers passed")
