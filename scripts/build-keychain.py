#!/usr/bin/env python3
"""Build pinned Qt 6 Keychain against the same Qt SDK used by the application."""
import argparse, subprocess
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument('--prefix', required=True)
p.add_argument('--arch')
p.add_argument('--build-dir', default='build-deps/qtkeychain')
p.add_argument('--source-dir', default='build-deps/qtkeychain-source')
p.add_argument('--cmake-arg', action='append', default=[])
p.add_argument('--jobs', default='3')
a=p.parse_args()
root=Path(__file__).resolve().parents[1]
source=Path(a.source_dir) if Path(a.source_dir).is_absolute() else root/a.source_dir
build=Path(a.build_dir) if Path(a.build_dir).is_absolute() else root/a.build_dir
commit='e86bc3cbb50b172be61ed857803a372412b6ad85'
def run(*args): subprocess.run(args,check=True)
if not (source/'.git').exists():
    source.parent.mkdir(parents=True, exist_ok=True)
    run('git','clone','https://github.com/frankosterfeld/qtkeychain.git',str(source))
if subprocess.run(['git','-C',str(source),'cat-file','-e',commit+'^{commit}'],
                  stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode != 0:
    run('git','-C',str(source),'fetch','origin',commit)
run('git','-C',str(source),'checkout','--detach',commit)
args=['cmake','-S',str(source),'-B',str(build),'-G','Ninja','-DCMAKE_BUILD_TYPE=Release','-DBUILD_WITH_QT5=OFF','-DBUILD_TRANSLATIONS=OFF','-DBUILD_TEST_APPLICATION=OFF','-DCMAKE_INSTALL_PREFIX='+str(Path(a.prefix).resolve())]
if a.arch: args.extend(['-DCMAKE_OSX_ARCHITECTURES='+a.arch,'-DCMAKE_OSX_DEPLOYMENT_TARGET=13.0'])
args.extend(a.cmake_arg)
run(*args); run('cmake','--build',str(build),'--parallel',str(a.jobs)); run('cmake','--install',str(build))
