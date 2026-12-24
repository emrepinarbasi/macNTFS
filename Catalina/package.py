"""Assemble an isolated, ad-hoc signed AppKit build and xcarchive. No upload."""
from pathlib import Path
import datetime, os, hashlib, re, plistlib, shutil, subprocess as sp

root = Path(__file__).resolve().parents[1]
out = Path(os.environ["LEGACY_BUILD"]).resolve()
stage = Path(os.environ.get("ENGINE_STAGE",out/"stage"))
app = out/"xcode/Build/Products/Release/MacNTFS.app"
archive = out/"MacNTFS.xcarchive"
assert not app.exists() and not archive.exists()
appID = "org.macntfs.MacNTFS.Catalina"
helperID = "org.macntfs.Catalina.MountHelper"
main = app/"Contents"
res = main/"Resources"
helper = main/"Library/HelperTools"/helperID
exe = main/"MacOS/MacNTFS"
plist = main/"Library/LaunchDaemons"/(helperID+".plist")
for folder in (exe.parent, helper.parent, plist.parent, res/"Components"): folder.mkdir(parents=True)
def call(*args):
    return sp.check_output(args,text=True).strip()
def copy(source,dest):
    shutil.copyfile(source,dest)
    assert Path(dest).read_bytes()==Path(source).read_bytes()
def dump(path,data):
    path.write_bytes(plistlib.dumps(data))
def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()

vendor = out/"macfuse-4.10.2.dmg"
license = out/"macFUSE-License.rtf"
assert digest(vendor) == "fcca8ec48742288dccdd36db65bb92c4fe4bc23c2c7c5b76aa0ac68e06aebe88"
assert digest(license) == "b02ce3f340a940adbd1eec69241d1f27eac77c1e6a84ccac723f675043be0af0"
for f in (vendor,license): copy(f,res/"Components"/f.name)
copy(root/"Resources/MacNTFS.icns",res/"MacNTFS.icns")
shutil.copytree(stage/"Resources/Engine",res/"Engine")
(res/"Engine/validation.json").write_text('{"schemaVersion":1,"records":[]}\n')
copy(out/"MacNTFS",exe)
copy(out/"Helper",helper)
expected = "/Library/Application Support/MacNTFS-Catalina/MacNTFS.app/Contents/Library/HelperTools/" + helperID
dump(plist,dict(Label=helperID, ProgramArguments=[expected],RunAtLoad=True,KeepAlive=True,ThrottleInterval=30,ExitTimeOut=120,ProcessType="Background"))
info = plistlib.loads((root/"Resources/Info.plist").read_bytes())
sdk = call("xcrun","--show-sdk-version")
xcode = call("xcodebuild","-version").splitlines()
parts = [int(t) for t in xcode[0].split()[1].split(".")]+[0,0]
build = call("xcrun","--show-sdk-build-version")
info.update(CFBundleIdentifier=appID,CFBundleExecutable="MacNTFS",CFBundleName="MacNTFS Catalina",
            CFBundleDisplayName="MacNTFS Catalina", CFBundleVersion="12",
            LSMinimumSystemVersion="10.15",CFBundleSupportedPlatforms=["MacOSX"],
            BuildMachineOSBuild=call("sw_vers","-buildVersion"),DTPlatformName="macosx",
            DTCompiler="com.apple.compilers.llvm.clang.1_0",DTPlatformBuild=build,
            DTPlatformVersion=sdk,DTSDKBuild=build,DTSDKName="macosx"+sdk,
            DTXcode="%02d%d%d"%tuple(parts[:3]),DTXcodeBuild=xcode[1].split()[-1])
dump(main/"Info.plist",info)
(main/"PkgInfo").write_bytes(b"APPL????")
for binary,identifier in [(helper,helperID),(res/"Engine/ntfs-3g","org.macntfs.engine"),
                            (res/"Engine/macntfs-health","org.macntfs.health"),(exe,appID)]:
    binary.chmod(0o755)
    if binary in (exe,helper): call("strip","-S",binary)
    assert call("lipo","-archs",binary) == "x86_64"
    assert re.search(r"minos 10\.15\b",call("otool","-l",binary)), binary
    deps = call("otool","-L",binary)
    assert all(name not in deps for name in ["libswift_Concurrency","FSKit.framework","SwiftUI.framework"])
    data = binary.read_bytes()
    assert os.fsencode(Path.home()) not in data and os.fsencode(root) not in data
    entitlements = ["--entitlements",root/"Resources/Engine.entitlements"] if identifier == "org.macntfs.engine" else []
    call("codesign","--force","--sign","-","--options","runtime","--timestamp=none","--identifier",identifier,*entitlements,app if binary==exe else binary)
    print("PASS",identifier,"x86_64 minos 10.15")
call("codesign","--verify","--deep","--strict",app)
print(call(exe,"--check"))
appPath = "Applications/MacNTFS.app"
call("ditto",app,archive/"Products"/appPath)
for name,bundle in [("MacNTFS","MacNTFS.app"),("Helper",helperID)]:
    call("ditto",out/(name+".dSYM"),archive/"dSYMs"/(bundle+".dSYM"))
meta = {k:info[k] for k in ("CFBundleIdentifier","CFBundleShortVersionString","CFBundleVersion")}
meta.update(ApplicationPath=appPath,Architectures=["x86_64"],SigningIdentity="Sign to Run Locally")
dump(archive/"Info.plist",dict(ArchiveVersion=2,ApplicationProperties=meta,
     CreationDate=datetime.datetime.utcfromtimestamp(exe.stat().st_mtime),Name="MacNTFS",SchemeName="MacNTFS"))
print("Ready",archive)
