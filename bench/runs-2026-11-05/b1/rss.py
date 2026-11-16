import resource, subprocess, sys, time
t=time.time(); rc=subprocess.call(sys.argv[1:]); w=(time.time()-t)*1000
print(f"rc={rc} wall_ms={w:.0f} maxrss_kb={resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss}", file=sys.stderr)
