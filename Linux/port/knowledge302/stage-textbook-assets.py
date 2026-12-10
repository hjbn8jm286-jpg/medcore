#!/usr/bin/env python3
"""Copy only reviewed, checksum-verified textbook assets; never touch user data."""
import hashlib,json,shutil,sys
from pathlib import Path
root,dest=map(Path,sys.argv[1:])
policies=[('9787524703235-illustrated','7907b6f6f49db61dc99351877b5bfa158f1f0960a31a5db222a224e0b8070c89','eb9eba35b0755847801fb94ac69cf1fb7a8e81537cd3b782f95344bd6b1e1925'),('9787524700302-figures','e85da52eb68730aa1f18cf9b5fd0629f3856fb43022e45f9594fe8905db7b072','43986f773e936f96e1f66b93b7ddef68345c6b8ac585207342e99bed07bd255c')]
selected={}
def checked(rel,pin):
 p=root/rel
 if p.is_symlink() or not p.is_file():raise ValueError('Missing or linked asset: '+str(rel))
 for parent in p.relative_to(root).parents:
  if (root/parent).is_symlink():raise ValueError('Linked directory')
 data=p.read_bytes()
 if hashlib.sha256(data).hexdigest()!=pin:raise ValueError('Asset checksum failed: '+str(rel))
 selected[rel]=pin
 return data
for name,mpin,tpin in policies:
 m=json.loads(checked(Path(name)/'manifest.json',mpin))
 if m['textSHA256']!=tpin:raise ValueError('Text pin mismatch')
 text=Path(name)/m['textFile'] if 'textFile' in m else Path('9787524700302-clean-reading-final.txt')
 checked(text,tpin)
 for f in m['figures']:
  relative=Path(f['file'])
  if relative.parts[0]!='figures' or len(relative.parts)!=2 or '..' in relative.parts:raise ValueError('Invalid figure path')
  checked(Path(name)/relative,f['sha256'])
for rel in selected:
 p=dest/rel
 if p.exists() and hashlib.sha256(p.read_bytes()).hexdigest()!=selected[rel]:raise ValueError('Refusing to replace different staged asset: '+str(p))
 p.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(root/rel,p)
print(json.dumps({'files':len(selected),'figures':len(selected)-4,'bytes':sum((dest/p).stat().st_size for p in selected)},ensure_ascii=False))
