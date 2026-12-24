import glob, hashlib, os
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
digest = lambda data: hashlib.sha256(data).hexdigest()
kinds = ["lib/*.odin", "src/*.odin"]
if os.environ.get("DAY_ENGINE") == "dream": kinds = ["engine/*.c", "engine/*.data", "engine/*.dream", "engine/*.h"]
files = sorted(f for kind in kinds for f in glob.glob(kind))
print(digest("".join(f"{f} {digest(open(f, 'rb').read().replace(bytes([13]), b''))}\n" for f in files).encode()))
