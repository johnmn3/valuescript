# JDK classes referenced by Clojure's classes (constant pool), missing from TeaVM's library + our stubs
import zipfile,subprocess,re,os,sys
jars=sys.argv[1:]
refs={}
for J in jars:
    z=zipfile.ZipFile(J)
    names=[n[:-6] for n in z.namelist() if n.endswith('.class')]
    for k in range(0,len(names),400):
        out=subprocess.run(['bash','-c',f'env -u JAVA_TOOL_OPTIONS javap -cp {J} -v '+' '.join("'"+n.replace('/','.')+"'" for n in names[k:k+400])],capture_output=True,text=True).stdout
        cur=None
        for line in out.split('\n'):
            m=re.match(r'Classfile jar:file:.*!/(.*)\.class',line)
            if m: cur=m.group(1); continue
            for c in re.findall(r'= Class\s+([\w/$]+)',line):
                if c.startswith('java/') or c.startswith('javax/'): refs.setdefault(c,set()).add(cur)
cl=set()
for n in zipfile.ZipFile('/home/user/w/teavm-spike/smoke/lib/teavm-classlib-0.14.1.jar').namelist():
    m=re.match(r'org/teavm/classlib/(.*)/T([^/]*)\.class$',n)
    if m: cl.add(m.group(1)+'/'+m.group(2))
for root in ['/home/user/w/teavm-spike/smoke/stubs3/src','/home/user/w/tvm1/stubs/src']:
    for d,_,fs in os.walk(root):
        for f in fs:
            if f.startswith('T') and f.endswith('.java'):
                rel=os.path.relpath(os.path.join(d,f),root+'/org/teavm/classlib'); cl.add(os.path.dirname(rel)+'/'+f[1:-5])
miss=sorted(c for c in refs if c not in cl)
for c in miss: print(c, len(refs[c]), sorted(refs[c])[:3])
