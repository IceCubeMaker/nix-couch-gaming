#!@python3@/bin/python3
import os
import shutil

def flatten(root):
    if not os.path.isdir(root):
        return
    for platform in sorted(os.listdir(root)):
        pdir = os.path.join(root, platform)
        if not os.path.isdir(pdir):
            continue
        to_move = []
        for dirpath, dirnames, filenames in os.walk(pdir):
            if dirpath == pdir:
                continue
            for fn in filenames:
                to_move.append(os.path.join(dirpath, fn))
        for src in to_move:
            fn = os.path.basename(src)
            dst = os.path.join(pdir, fn)
            if os.path.exists(dst):
                base, ext = os.path.splitext(fn)
                i = 1
                while os.path.exists(os.path.join(pdir, "{}_{}{}".format(base, i, ext))):
                    i += 1
                dst = os.path.join(pdir, "{}_{}{}".format(base, i, ext))
            shutil.move(src, dst)
        for dirpath, dirnames, filenames in os.walk(pdir, topdown=False):
            if dirpath == pdir:
                continue
            try:
                os.rmdir(dirpath)
            except OSError:
                pass

if __name__ == "__main__":
    flatten(os.environ.get("ROM_ROOT", os.path.expanduser("~/Games/ROMs")))
