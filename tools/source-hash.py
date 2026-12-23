import glob, hashlib, os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
digest = lambda data: hashlib.sha256(data).hexdigest()
files = sorted(glob.glob("lib/*.odin")) + sorted(glob.glob("src/*.odin"))
print(digest("".join(f"{f} {digest(open(f, 'rb').read().replace(bytes([13]), b''))}\n" for f in files).encode()))
