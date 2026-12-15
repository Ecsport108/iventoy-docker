# Runs the stage script's own Office check (iventoy-software.ps1, loaded without running the
# stage) on each file and prints "name<TAB>pass|fail|other<TAB>first problem".
#   pwsh -File test/office/check.ps1 <iventoy-software.ps1> <iventoy-software.json> <file.xml>...
param([string]$Script, [string]$Catalog, [Parameter(ValueFromRemainingArguments)][string[]]$Files)
$ErrorActionPreference = 'Stop'
$ast = [System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($Script, [Text.Encoding]::UTF8), [ref]$null, [ref]$null)
foreach ($fn in 'Read-XmlFile', 'Test-OfficeXml', 'Get-OfficeXmlProblems') {
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $true) | Select-Object -First 1
    if (-not $def) { throw "function $fn not found in $Script" }
    . ([scriptblock]::Create($def.Extent.Text))
}
$tools = Get-Content -LiteralPath $Catalog -Raw | ConvertFrom-Json
foreach ($f in $Files) {
    $f = (Resolve-Path -LiteralPath $f).ProviderPath
    $n = Split-Path $f -Leaf
    if (-not (Test-OfficeXml $f)) { "$n`tother`t"; continue }
    $p = @(Get-OfficeXmlProblems $f)
    if ($p) { "$n`tfail`t$($p[0])" } else { "$n`tpass`t" }
}
