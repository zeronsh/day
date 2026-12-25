import os, subprocess, sys

here = os.path.dirname(os.path.abspath(__file__))
libraries, rounds, only = sys.argv[1:3], int(sys.argv[3]) if len(sys.argv) > 3 else 7, sys.argv[4:]
out = os.path.join(here, "../../build/host")
os.makedirs(out, exist_ok=True)
programs = [os.path.join(out, f"calls-{i}") for i in range(2)]
for library, program in zip(libraries, programs):
    subprocess.run(["clang", "-O2", "-I" + os.path.join(here, "../../include"), os.path.join(here, "calls.c"), library, "-lm", "-ldl", "-lpthread", "-o", program], check=True)

times = [{}, {}]
for i in range(rounds):
    for side in (0, 1) if i % 2 else (1, 0):
        text = subprocess.run([programs[side], "5"] + only, capture_output=True, text=True, check=True).stdout
        for line in text.splitlines():
            name, time = line.split()
            times[side].setdefault(name, []).append(float(time))

middle = lambda values: sorted(values)[len(values) // 2]
print(f"{'nanoseconds':20}{'first':>10}{'second':>10}{'least':>8}{'middle':>8}")
for name, first in times[0].items():
    second = times[1][name]
    print(f"{name:20}{min(first):10.2f}{min(second):10.2f}{min(first) / min(second):8.3f}{middle(first) / middle(second):8.3f}")
