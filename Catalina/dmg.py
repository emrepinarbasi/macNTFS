"""Catalina / Intel layout, using v1.0's read-only Finder disk image builder."""
import os, subprocess as sp, sys, tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = root/"scripts/dmg"
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    bg = (source/"background.swift").read_text().replace("5.5.0","4.10.2").replace("macOS 15.4+","macOS 10.15–15").replace("561,351,110,13","540,351,135,13")
    bg = bg.replace("text(title,515","text(\"Intel · Catalina\",515")
    (tmp/"background.swift").write_text(bg)
    s = (source/"build.py").read_text()
    s = s.replace("org.macntfs.MacNTFS","org.macntfs.MacNTFS.Catalina").replace("org.macntfs.MountHelper","org.macntfs.Catalina.MountHelper")
    s = s.replace("'1.0','10'","'1.0','11'").replace("5.5.0","4.10.2").replace('identifier "macfuse-5"', 'identifier "macfuse-4"')
    s = s.replace("92c21ef2db4199bcf5bddc8e6efb57b23ecb9715f74ab38cba2c77ab226d3830","fcca8ec48742288dccdd36db65bb92c4fe4bc23c2c7c5b76aa0ac68e06aebe88")
    s = s.replace("['Apple Silicon','Universal']","['Catalina']")
    s = s.replace("({'arm64'} if platform=='Apple Silicon' else {'arm64','x86_64'})","{'x86_64'}")
    s = s.replace("    components = ", """    assert info['LSMinimumSystemVersion'] == '10.15'
    components = """)
    s = s.replace("        arches=run", """        assert b'minos 10.15' in run('/usr/bin/otool','-l',app/'Contents'/path)
        arches=run""")
    assert "arm64" not in s and "macfuse-5" not in s
    (tmp/"build.py").write_text(s)
    sp.run([sys.executable,"-B",tmp/"build.py",sys.argv[1],sys.argv[2],"Catalina"],check=True)
