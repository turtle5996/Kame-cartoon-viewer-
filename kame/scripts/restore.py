#!/usr/bin/env python3
"""Restore a verified SQLite backup. Stop Kame before running this command."""
import argparse, pathlib, sqlite3, shutil, time
p=argparse.ArgumentParser(description='Stop Kame first. Restore a Kame SQLite backup.');p.add_argument('backup',type=pathlib.Path);p.add_argument('data_dir',type=pathlib.Path);p.add_argument('--server-stopped',action='store_true',required=True);args=p.parse_args()
c=sqlite3.connect(f'file:{args.backup.resolve()}?mode=ro',uri=True)
assert c.execute('PRAGMA integrity_check').fetchone()[0]=='ok','Backup is corrupt'
assert c.execute('PRAGMA user_version').fetchone()[0]==1,'Unsupported backup version'
for table in ['users','books','progress','sessions']:c.execute(f'SELECT count(*) FROM {table}').fetchone()
c.close();args.data_dir.mkdir(parents=True,exist_ok=True);dest=args.data_dir/'kame.sqlite'
if dest.exists():
    saved=args.data_dir/'backups'/f'before-restore-{time.time_ns()}.sqlite';saved.parent.mkdir(exist_ok=True);old=sqlite3.connect(dest);target=sqlite3.connect(saved);old.backup(target);target.close();old.close()
for suffix in ['-wal','-shm']:
    path=pathlib.Path(str(dest)+suffix)
    if path.exists():path.unlink()
shutil.copy2(args.backup,dest)
c=sqlite3.connect(dest);c.execute('DELETE FROM sessions');c.commit();c.close()
print('Restored. All sessions revoked. Start Kame and sign in again.')
