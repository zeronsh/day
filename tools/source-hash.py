import glob, hashlib, os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
digest = lambda data: hashlib.sha256(data).hexdigest()
files = sorted(f for kind in ("c", "data", "dream", "h") for d in ("engine", "src", "src/day") for f in glob.glob(f"{d}/*.{kind}"))
print(digest("".join(f"{f} {digest(open(f, 'rb').read().replace(bytes([13]), b''))}\n" for f in files).encode()))
