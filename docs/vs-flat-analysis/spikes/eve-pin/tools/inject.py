#!/usr/bin/env python3
"""inject.py <NOTES.md> <logs-dir> — refresh the generated blocks of NOTES.md from the logs: the text between
`<!--GEN:name-->` and `<!--/GEN:name-->` is replaced by finalize.py's `<<name>>` fragment (tables as they are, the other
fragments as a fenced block)."""
import os, re, subprocess, sys
notes, logs = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
out = subprocess.run([sys.executable, '-I', os.path.join(here, 'finalize.py'), logs], capture_output=True, text=True).stdout
frags = {}
for m in re.finditer(r'\n<<(\w[\w-]*)>>\n(.*?)(?=\n<<\w[\w-]*>>\n|\Z)', '\n' + out, re.S):
    frags[m.group(1)] = m.group(2).strip('\n')
s = open(notes).read()
def repl(m):
    name = m.group(1)
    body = frags.get(name, '(not generated)')
    body = body.replace('/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad', '<scratch>')
    if not body.lstrip().startswith('|'): body = '```\n' + body + '\n```'
    return f'<!--GEN:{name}-->\n{body}\n<!--/GEN:{name}-->'
s2 = re.sub(r'<!--GEN:([\w-]+)-->.*?<!--/GEN:\1-->', repl, s, flags=re.S)
open(notes, 'w').write(s2)
print('injected:', ', '.join(sorted(set(re.findall(r'<!--GEN:([\w-]+)-->', s2)))))
