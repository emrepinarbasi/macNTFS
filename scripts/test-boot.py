"""Simulated macFUSE start without launchd registration, hardware or OS policy changes."""
from pathlib import Path
import os, subprocess as sp, tempfile, re, textwrap, platform
root = Path(__file__).resolve().parents[1]
s = (root/"Sources/App/SetupActions.swift").read_text().split("#if arch(x86_64)\nimport Foundation\nimport Darwin")[-1].split("\n#else")[0]
assert "enum FUSEStartup" in s
def literal(name):
    return textwrap.dedent(re.search('let '+name+' = #"""\\n(.*?)\\n +"""#',s,re.S).group(1))
with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp)
    sp.run(["/usr/bin/osacompile","-o",d/"authorization.scpt","-e",literal("authorization")], check=True)
    sp.run(["/bin/sh","-n","-c",literal("installCommand")],check=True)
    boot = literal("boot")
    assert "/dev/disk" not in boot and "sudo " not in boot
    assert all(a not in boot for a in ["unload","diskutil","kmutil","mount -"])
    assert all(k not in s for k in ['"KeepAlive"', '"StandardOutPath"', '"MachServices"'])
    assert '"RunAtLoad":true' in s and '"UserName":user' in s
    print("PASS setup script syntax and one-shot, non-root job definition")
    mock = d/"stub"
    mock.write_text('''#!/bin/sh
set -eu
op=$1
shift
case "$op" in
id) echo "$UID_TEST";;
os) echo "$OS";;
arch) echo "$ARCH";;
meta) echo "$VERSION";;
sysctl)
    case "$2" in
    hw.optional.arm64) echo "$ARM";;
    vfs.generic.macfuse.version.number) cat loaded;;
    *) exit 7;;
    esac;;
codesign) test "$TRUST" = 1;;
driver) echo "$*" >>calls; if test "$OK" = 1;then echo "$VERSION" >loaded;fi;;
sleep) true;;
*) exit 8;;
esac
''')
    mock.chmod(0o700)
    for path,name in [('/usr/bin/id','id'),('/usr/bin/uname','arch'),('/usr/bin/sw_vers','os'),
                      ('/usr/libexec/PlistBuddy','meta'),('/usr/sbin/sysctl','sysctl'),('/usr/bin/codesign','codesign'),('/bin/sleep','sleep')]:
        boot=boot.replace(path,'./stub '+name)
    boot=boot.replace('test -d "$fs"', 'test "$FS" = 1').replace('test -d "$standard"', 'test "$STD" = 1').replace('test -d "$legacy"', 'test "$LEGACY" = 1')
    boot=boot.replace('"$cli" kernel-extension','./stub driver modern kernel-extension').replace('            "$cli" ;;','            ./stub driver legacy ;;')
    boot=re.sub(r'(?m)^(\s*)"\$cli" ;;',r'\1./stub driver legacy ;;',boot)
    assert '"$cli" ;;' not in boot and '/usr/bin/codesign' not in boot
    def test(title, expected="", rc=0, prior="", **updates):
        (d/"loaded").write_text(prior)
        (d/"calls").write_text("")
        env=dict(UID_TEST='501',OS='15.7.9',ARCH='x86_64',ARM='0',VERSION='5.5.0',TRUST='1',OK='1',FS='1',STD='1',LEGACY='0')
        env.update(updates)
        result=sp.run(['/bin/sh','-c',boot],cwd=d,env=env,capture_output=True)
        calls=(d/"calls").read_text().strip()
        assert (rc,expected)==(result.returncode,calls),(title,result.returncode,result.stderr,calls)
        print("PASS", title)
    modern="modern kernel-extension --output json load"
    test("approved Intel driver",modern)
    test("already loaded",prior="5.5.0")
    test("different loaded driver",prior="4.10.2",rc=78)
    test("missing package",FS="0")
    test("no app",STD="0")
    test("signature refusal",TRUST="0",rc=1)
    test("failed activation does not loop",modern,rc=69,OK="0")
    test("Catalina driver","legacy",OS="10.15.7",VERSION="4.10.2",STD="0",LEGACY="1")
    test("Legacy with existing driver",modern,OS="13.0",STD="0",LEGACY="1")
    test("arm64 excluded",ARCH="arm64",ARM="1")
    test("Rosetta excluded",ARM="1")
    test("newer macOS uses FSKit",OS="26.1")
    test("reject root",UID_TEST="0",rc=77)
    test("incompatible driver",VERSION="5.6.0",STD="0",LEGACY="1",rc=78)
