#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$PlayerPath,
    [string]$CertificateThumbprint,
    [string]$TimestampUrl,
    [string]$Python = 'python',
    [string]$Zig = 'zig.exe',
    [int]$MaxMB = 0
)
$ErrorActionPreference='Stop'
# A local toolchain settings file is optional. Tools on PATH work on build servers.
$localTools=Join-Path $PSScriptRoot 'installer\tools.local.json'
if(Test-Path -LiteralPath $localTools){
    $local=Get-Content -LiteralPath $localTools -Raw -Encoding UTF8 | ConvertFrom-Json
    $env:PATH=($local.paths -join ';')+';'+$env:PATH
    if(!$PSBoundParameters.ContainsKey('Python')){$Python=$local.python}
    if(!$PSBoundParameters.ContainsKey('Zig')){$Zig=$local.zig}
    foreach($n in @('GOPATH','GOCACHE','DOTNET_ROOT','DOTNET_CLI_HOME','NUGET_PACKAGES')){
        if($local.$n){[Environment]::SetEnvironmentVariable($n,$local.$n,'Process')}
    }
}
if($PlayerPath){$PlayerPath=(Resolve-Path -LiteralPath $PlayerPath).Path}
$root=$PSScriptRoot
$installer=Join-Path $root 'installer'
$out=Join-Path $root 'dist'
$stage=Join-Path $installer 'build'
$utf=New-Object System.Text.UTF8Encoding($false)
function Invoke-CheckedCommand([string]$Tool,[string[]]$Arguments) {
    & $Tool @Arguments
    if($LASTEXITCODE -ne 0){throw "$Tool failed ($LASTEXITCODE)"}
}
function Set-ReleaseSignature([string]$File) {
    if(!$CertificateThumbprint){return}
    Invoke-CheckedCommand $sign ($flags+@($File))
    Invoke-CheckedCommand $sign @('verify','/pa','/v',$File)
}
New-Item -ItemType Directory -Force -Path $stage,$out | Out-Null
$project=[xml][IO.File]::ReadAllText((Join-Path $root 'CloudLitePlayer\CloudLitePlayer.csproj'))
$version=[string]($project.SelectSingleNode('//PropertyGroup/Version').InnerText)
if($version -notmatch '^\d+\.\d+\.\d+$'){throw 'Need x.y.z in csproj'}
$name="PureTune-$version-Setup-x64.exe"
$setup=Join-Path $out $name
$env:CGO_ENABLED='0'
$env:GOARCH='amd64'
$env:GOOS='windows'
Push-Location $installer
try {
    if(!$PlayerPath) {
        $release=Join-Path $stage 'release'
        $compiler=(Get-Command $Zig).Source
        Invoke-CheckedCommand $Python @('-B',"$root\Launcher\publish.py",'--zig',$compiler,'--output',$release)
        $PlayerPath=Join-Path $release 'PureTune.exe'
    }
    $player=Join-Path $stage 'PureTune.exe'
    if((Get-Item -LiteralPath $PlayerPath).VersionInfo.FileVersion -ne $version){throw "Player version must match $version"}
    Copy-Item -LiteralPath $PlayerPath -Destination $player -Force
    $defines=@('/V2','/INPUTCHARSET','UTF8')
    if($CertificateThumbprint) {
        if($CertificateThumbprint -notmatch '^[a-fA-F0-9]{40}$'){throw 'Invalid signing thumbprint'}
        $sign=(Get-Command signtool.exe).Source
        $flags=@('sign','/sha1',$CertificateThumbprint,'/fd','SHA256')
        if($TimestampUrl) {
            if($TimestampUrl -notmatch '^https?://[A-Za-z0-9./_-]+$'){throw 'Invalid timestamp URL'}
            $flags+=@('/tr',$TimestampUrl,'/td','SHA256')
        }
        $defines+='/DSIGN'
        $line='@"'+$sign+'" '+($flags -join ' ')+' "%~1"'
        [IO.File]::WriteAllText("$installer\sign.cmd",$line,[Text.Encoding]::Default)
    } else {Write-Warning 'Unsigned build. No code signing certificate was supplied.'}
    Set-ReleaseSignature $player
    $hash=(Get-FileHash -LiteralPath $player -Algorithm SHA256).Hash
    [IO.File]::WriteAllText("$stage\version.nsh",('!define VERSION "'+$version+'"'),$utf)
    $license=[IO.File]::ReadAllText("$root\LICENSE")+"`n`nQRC`n"+[IO.File]::ReadAllText("$root\LICENSE.qrc")
    Push-Location "$installer\host"
    try {
        Invoke-CheckedCommand 'go' @('mod','download')
        $std=(& go env GOROOT)
        $license+="`n`nGo`n"+[IO.File]::ReadAllText((Join-Path $std 'LICENSE'))
        foreach($module in @('github.com/lxn/win','golang.org/x/sys')){
            $location=(& go list -m -f '{{.Dir}}' $module)
            if(!$location){throw "No source for $module"}
            $license+="`n`n$module`n"+[IO.File]::ReadAllText((Join-Path $location 'LICENSE'))
        }
    } finally {Pop-Location}
    [IO.File]::WriteAllText("$stage\LICENSE.txt",$license,$utf)
    $manifest=[IO.File]::ReadAllText("$installer\host.manifest")
    $manifest=$manifest.Replace('version="1.0.0.0"','version="'+$version+'.0"')
    Push-Location "$installer\host"
    try {
        if(Test-Path -LiteralPath '.\resources.syso'){Remove-Item -LiteralPath '.\resources.syso'}
        Invoke-CheckedCommand 'go' @('test','./...')
        foreach($component in @('Provision','SetupHost')){
            $template=$manifest
            if($component -eq 'Provision'){$template=$template.Replace('asInvoker','requireAdministrator')}
            [IO.File]::WriteAllText("$stage\app.manifest",$template,$utf)
            Invoke-CheckedCommand 'rsrc' @('-arch','amd64','-ico',"$root\CloudLitePlayer\Assets\app.ico",'-manifest',"$stage\app.manifest",'-o','resources.syso')
            Invoke-CheckedCommand 'go' @('build','-trimpath','-ldflags',"-s -w -H=windowsgui -X main.version=$version -X main.digest=$hash",'-o',"$stage\$component.exe",'.')
            Set-ReleaseSignature "$stage\$component.exe"
        }
    } finally {Pop-Location}
    Invoke-CheckedCommand 'makensis.exe' ($defines+@('PureTune.nsi'))
    Set-ReleaseSignature $setup
    $file=Get-Item -LiteralPath $setup
    if($MaxMB -gt 0 -and $file.Length -gt ($MaxMB * 1MB)){throw 'Installer exceeds MaxMB'}
    $checksum=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$out\SHA256SUMS.txt","$checksum  $name`r`n",$utf)
    Write-Output "$setup  $($file.Length) bytes  $checksum"
} finally {Pop-Location}
