"""Build a read-only Finder installer for the already notarized app, then verify its contents."""
import argparse
import contextlib
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess as sp
import tempfile
import time

from ds_store import DSStore
from mac_alias import Alias, Bookmark

def run(*args):
    return sp.check_output([str(x) for x in args])

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

@contextlib.contextmanager
def mount(image, name, readonly):
    raw=run('/usr/bin/hdiutil','attach','-plist','-nobrowse','-noautoopen',
            '-readonly' if readonly else '-readwrite',image)
    entities=plistlib.loads(raw)['system-entities']
    device=entities[0]['dev-entry']
    try:
        root,=[Path(n['mount-point']) for n in entities if n.get('mount-point')]
        if root != Path('/Volumes')/name or root.is_symlink():
            raise RuntimeError('Unexpected mount point')
        yield root
    finally:
        for i in range(4):
            if sp.call(['/usr/bin/hdiutil','detach',device])==0:
                break
            time.sleep(2)
        else:
            raise RuntimeError('Normal detach did not complete for '+device)

def layout(root):
    background=str(root/'.background'/'Setup.tiff')
    with DSStore.open(str(root/'.DS_Store'),'w+') as db:
        db['.']['vSrn']=('long',1)
        db['.']['bwsp']={
            'ShowStatusBar':False,'ShowToolbar':False,'ShowTabView':False,
            'ContainerShowSidebar':False,'ShowPathbar':False,'ShowSidebar':False,
            'WindowBounds':'{{185, 150}, {692, 388}}','SidebarWidth':0,
            'PreviewPaneVisibility':False}
        db['.']['icvp']={
            'viewOptionsVersion':1,'backgroundType':2,
            'backgroundImageAlias':Alias.for_file(background).to_bytes(),
            'backgroundColorRed':1.0,'backgroundColorGreen':1.0,'backgroundColorBlue':1.0,
            'gridOffsetX':0.0,'gridOffsetY':0.0,'gridSpacing':100.0,'arrangeBy':'none',
            'showIconPreview':True,'showItemInfo':False,'labelOnBottom':True,'textSize':14.0,
            'iconSize':128.0,'scrollPositionX':0.0,'scrollPositionY':0.0}
        db['.']['pBBk']=Bookmark.for_file(background)
        db['.']['icvl']=('type',b'icnv')
        db['MacNTFS.app']['Iloc']=(134,154)

def verify(app,platform):
    info=plistlib.loads((app/'Contents/Info.plist').read_bytes())
    assert (info['CFBundleIdentifier'],info['CFBundleShortVersionString'],info['CFBundleVersion'])==('org.macntfs.MacNTFS','1.0.1','12')
    assert (app/'Contents/Resources'/info['CFBundleIconFile']).is_file()
    components = app/'Contents/Resources/Components'
    assert (components/'macFUSE-License.rtf').stat().st_size > 20000
    vendor = components/'macfuse-5.5.0.dmg'
    assert digest(vendor) == '92c21ef2db4199bcf5bddc8e6efb57b23ecb9715f74ab38cba2c77ab226d3830'
    run('/usr/bin/codesign','--verify','--strict','-R=anchor apple generic and certificate leaf[subject.OU] = "3T5GSNBU6W" and identifier "macfuse-5"',vendor)
    run('/usr/bin/xcrun','stapler','validate',vendor)
    run('/usr/bin/codesign','--verify','--deep','--all-architectures','--strict',
        '-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "8L6466N7PQ" and identifier "org.macntfs.MacNTFS"',app)
    for path in ('MacOS/MacNTFS','Library/HelperTools/org.macntfs.MountHelper','Resources/Engine/ntfs-3g','Resources/Engine/macntfs-health'):
        arches=run('/usr/bin/lipo','-archs',app/'Contents'/path).decode().split()
        assert set(arches)==({'arm64'} if platform=='Apple Silicon' else {'arm64','x86_64'}), (path,arches)
    print(run('/usr/bin/xcrun','stapler','validate',app).decode(),flush=True)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('app',type=Path)
    parser.add_argument('dest',type=Path)
    parser.add_argument('platform',choices=['Apple Silicon','Universal'])
    args=parser.parse_args()
    app=args.app.resolve(strict=True)
    out=args.dest.resolve()
    label=args.platform
    name='MacNTFS v1.0.1 '+label
    if out.exists() or (Path('/Volumes')/name).exists() or out.suffix!='.dmg':
        raise RuntimeError('Use a new .dmg path and unmount any previous image first')
    verify(app,label)
    script=Path(__file__).resolve().with_name('background.swift')
    with tempfile.TemporaryDirectory() as tmp:
        work=Path(tmp)
        image=work/'temp.dmg'
        run('/usr/bin/swiftc','-warnings-as-errors',script,'-o',work/'background')
        sp.run([work/'background',label],cwd=work,check=True)
        run('/usr/bin/tiffutil','-cathidpicheck',work/(label+'-1.png'),work/(label+'-2.png'),'-out',work/'Setup.tiff')
        run('/usr/bin/hdiutil','create','-size','80m','-type','UDIF','-fs','HFS+','-volname',name,'-layout','SPUD',image)
        with mount(image,name,False) as root:
            run('/usr/bin/ditto','--noacl','--noqtn',app,root/'MacNTFS.app')
            (root/'.background').mkdir()
            shutil.copyfile(work/'Setup.tiff',root/'.background/Setup.tiff')
            shutil.copyfile(app/'Contents/Resources/MacNTFS.icns',root/'.VolumeIcon.icns')
            run('/usr/bin/SetFile','-a','C',root)
            layout(root)
        run('/usr/bin/hdiutil','convert',image,'-format','UDZO','-imagekey','zlib-level=9','-o',work/'release.dmg')
        dmg=work/'release.dmg'
        run('/usr/bin/hdiutil','verify',dmg)
        with mount(dmg,name,True) as root:
            assert {p.name for p in root.iterdir() if not p.name.startswith('.')}=={'MacNTFS.app'}
            target=root/'MacNTFS.app'
            run('/usr/bin/diff','-qr',app,target)
            verify(target,label)
            print(run('/usr/bin/syspolicy_check','distribution',target).decode(),flush=True)
            assert digest(root/'.background/Setup.tiff')==digest(work/'Setup.tiff')
            with DSStore.open(str(root/'.DS_Store'),'r') as db:
                assert db['MacNTFS.app']['Iloc']==(134,154)
                assert db['.']['icvp']['backgroundType']==2
        with out.open('xb') as dest, dmg.open('rb') as source:
            shutil.copyfileobj(source,dest)
        assert digest(out)==digest(dmg)
        print('PASS',label,'app, icon, window, signature, ticket, architecture and image',digest(out),flush=True)

if __name__=='__main__':
    main()
