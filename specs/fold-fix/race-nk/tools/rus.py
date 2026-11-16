# rus.py N cmd... : run N times, print wall, user, sys, minor/major faults, voluntary/involuntary ctx switches (best wall)
import os,sys,time,subprocess,resource
N=int(sys.argv[1]); cmd=sys.argv[2:]; rs=[]
for i in range(N):
    a=time.perf_counter(); p=subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.PIPE,cwd='/home/user/w/bin',env=dict(PATH=os.path.expanduser('~/.local/bin')+':/usr/bin:/bin',HOME=os.environ['HOME']))
    out,err=p.communicate(); _,st,ru=os.wait4(p.pid,0) if False else (None,None,None)
    w=time.perf_counter()-a
    rs.append(w)
# rusage of children aggregated: rerun once more measuring RUSAGE_CHILDREN delta
r0=resource.getrusage(resource.RUSAGE_CHILDREN); a=time.perf_counter()
p=subprocess.run(cmd,capture_output=True,cwd='/home/user/w/bin',env=dict(PATH=os.path.expanduser('~/.local/bin')+':/usr/bin:/bin',HOME=os.environ['HOME']))
w=time.perf_counter()-a; r1=resource.getrusage(resource.RUSAGE_CHILDREN)
m=[l for l in p.stdout.decode().split('\n') if l.startswith('MAIN')]
print(f'best {min(rs)*1000:.0f} ms | last: wall {w*1000:.0f} user {1000*(r1.ru_utime-r0.ru_utime):.0f} sys {1000*(r1.ru_stime-r0.ru_stime):.0f} minflt {r1.ru_minflt-r0.ru_minflt} majflt {r1.ru_majflt-r0.ru_majflt} nvcsw {r1.ru_nvcsw-r0.ru_nvcsw} nivcsw {r1.ru_nivcsw-r0.ru_nivcsw} | {m[0][:120] if m else ""}')
