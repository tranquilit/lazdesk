#!/usr/bin/env python3
"""Inspect direct link dependencies, without executing the input binary.

This is NOT a complete dlopen trace nor a test of session/capture permissions.
Use it for the executables produced by build_turbojpeg.py.
"""
from __future__ import annotations
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

# Other native LazDesk modules, TLS libraries, etc. may legitimately remain dynamic.
FORBIDDEN = re.compile(r'(?:turbojpeg|libgcc_s[^/]*\.dll|libstdc\+\+[^/]*\.dll|libwinpthread[^/]*\.dll)', re.I)

def invoke(argv: list[str]) -> str:
    if not shutil.which(argv[0]):
        raise RuntimeError('Tool not found: '+argv[0])
    env=os.environ.copy(); env["LC_ALL"]="C"
    p=subprocess.run(argv,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,env=env)
    if p.returncode:
        raise RuntimeError('Inspection failed: '+p.stdout)
    return p.stdout

def inspect(path: Path, objdump: str = 'objdump') -> tuple[str,list[str],str]:
    with path.open('rb') as f: head=f.read(4)
    if head == b'\x7fELF':
        data=invoke(['readelf','-d',str(path)])
        return 'ELF',re.findall(r'\(NEEDED\).*?\[(.*?)\]',data),data
    if head[:2] == b'MZ':
        data=invoke([objdump,'-p',str(path)])
        return 'PE',re.findall(r'DLL Name:\s*(\S+)',data),data
    if head in [b'\xcf\xfa\xed\xfe',b'\xfe\xed\xfa\xcf',b'\xca\xfe\xba\xbe',b'\xbe\xba\xfe\xca']:
        data=invoke(['otool','-L',str(path)])
        return 'Mach-O',[line.strip().split(' (',1)[0] for line in data.splitlines()[1:] if ' (compatibility ' in line],data
    raise RuntimeError('Unrecognized executable format: '+str(path))

def violations(kind: str, deps: list[str]) -> list[str]:
    bad=[]
    for dependency in deps:
        if FORBIDDEN.search(dependency):
            bad.append(dependency)
    return bad

def main() -> int:
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('binary',type=Path)
    p.add_argument('--report',type=Path)
    p.add_argument('--objdump', default='objdump', help='Explicit MinGW/LLVM objdump path for PE files')
    p.add_argument('--verbose', action='store_true', help='Also display the full objdump/readelf/otool output')
    args=p.parse_args()
    kind,deps,data=inspect(args.binary,args.objdump)
    bad=violations(kind,deps)
    lines=['Executable: '+str(args.binary),'Format: '+kind,
      'Direct dependencies:']+['  '+d for d in dict.fromkeys(deps)]
    lines+=['RESULT: '+('FAILURE: '+', '.join(bad) if bad else 'no TurboJPEG or MinGW runtime DLL direct dependencies detected'),
      'Limitations: does not cover dlopen/LoadLibrary, desktop/GPU plugins, or all transitive dependencies.',
      'Other native dependencies are outside the TurboJPEG-only profile.',
      'Linux: also verify installed system packages on the target machine. macOS: non-Apple dylibs remain external.']
    summary='\n'.join(lines)
    print(summary)
    # A complete objdump -p can exceed several hundred KiB:
    # avoid flooding the terminal; keep the raw trace only when requested.
    if args.verbose:
        print('\n--- detailed native inspection ---\n'+data)
    if args.report:
        args.report.parent.mkdir(parents=True,exist_ok=True)
        args.report.write_text(summary+'\n\n--- detailed native inspection ---\n'+data,encoding='utf-8')
    return int(bool(bad))

if __name__=='__main__':
    try: sys.exit(main())
    except (OSError,RuntimeError) as exc:
        print('ERROR: '+str(exc),file=sys.stderr); sys.exit(2)
