import os, re, subprocess, sys
vm, image = sys.argv[1:]
print("setting  limit  fuel  status  footprint MiB  resident MiB  said")
for setting in (None, "0"):
    for limit in (128, 2048):
        for fuel in (300, 600, 1000, 2000, 3000, 5000, 10000, 20000, 40000, 60000, 100000):
            env = dict(os.environ)
            if setting: env["MallocLargeCache"] = setting
            ran = subprocess.run(["/usr/bin/time", "-l", vm, "exec", image, "--memory", str(limit), "--fuel", str(fuel), "--", "abc"], env=env, capture_output=True, text=True)
            err = ran.stderr
            f = int(re.search(r"(\d+)\s+peak memory footprint", err)[1]) >> 20
            r = int(re.search(r"(\d+)\s+maximum resident", err)[1]) >> 20
            print(setting, limit, fuel, ran.returncode, f, r, err.splitlines()[0][:60], flush=True)
