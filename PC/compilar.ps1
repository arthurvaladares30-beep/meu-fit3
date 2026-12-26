# Gera MeuFit3-PC.exe com o compilador que já vem no Windows. Não instala nada.
Set-Location $PSScriptRoot
$fx = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"; $md = "$env:WINDIR\System32\WinMetadata"; $gac = "$env:WINDIR\Microsoft.NET\assembly\GAC_MSIL"
$ref = 'System.Runtime', 'System.Runtime.InteropServices.WindowsRuntime', 'System.Threading.Tasks', 'System.IO' | ForEach-Object { '/r:' + (Get-ChildItem "$gac\$_\*\*.dll" | Select-Object -First 1 -ExpandProperty FullName) }
$ref += 'Devices', 'Foundation', 'Storage', 'Networking' | ForEach-Object { "/r:$md\Windows.$_.winmd" }
& "$fx\csc.exe" /nologo /target:winexe /platform:x64 /out:MeuFit3-PC.exe "/r:$fx\System.Runtime.WindowsRuntime.dll" /r:System.Windows.Forms.dll /r:System.Drawing.dll $ref nucleo.cs programa.cs
