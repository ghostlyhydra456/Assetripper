@echo off
rem AFS Packer (MaikelChan, MIT) - bundled with Hydra Game Unpacker by GhostlyHydra
rem   AFSPacker -e <input_afs_file> <output_dir>  :  Extract AFS archive
rem   AFSPacker -c <input_dir> <output_afs_file>  :  Create AFS archive
rem   AFSPacker -i <input_afs_file>               :  Show AFS information
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools-src\AFS\AFSPacker-cli.ps1" %*
