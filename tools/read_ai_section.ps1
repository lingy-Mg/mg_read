<#
.SYNOPSIS
按任务读取仓库 Markdown。省略标题时仅列标题，指定时只返回该标题到下一个标题之间的内容。
.DESCRIPTION
路径相对仓库根目录。支持 ATX 标题及本仓库使用的 Markdown 锚点，忽略围栏代码中的示例标题。
较长输出按页返回，不跟随链接、不自动展开子章节。只读本地文件。
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory, Position=0)][string]$Path,
  [Parameter(Position=1)][string]$Heading,
  [ValidateRange(1, 2147483647)][int]$Page = 1
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$file, $anchor = $Path -split '#', 2
$fullPath = [IO.Path]::GetFullPath($file, $root)
$relative = [IO.Path]::GetRelativePath($root, $fullPath)
if ($relative -match '^\.\.([\\/]|$)' -or [IO.Path]::IsPathRooted($relative) -or [IO.Path]::GetExtension($file) -ne '.md') {
  throw '请使用仓库内的 Markdown 路径。'
}
if ($anchor -and $Heading) { throw '请在路径锚点和标题中选择一种。' }

$lines = [IO.File]::ReadAllLines($fullPath)
$fence = $null
$sections = @(
  for ($i = 0; $i -lt $lines.Length; $i++) {
    $line = $lines[$i]
    if ($fence) {
      if ($line -match $fence) { $fence = $null }
      continue
    }
    if ($line -match '^ {0,3}(`{3,}|~{3,})') {
      $mark = $Matches[1]
      $fence = '^ {0,3}' + $mark[0] + '{' + $mark.Length + ',}\s*$'
      continue
    }
    if ($line -match '^ {0,3}#{1,6}\s+(.+?)\s*$') {
      $title = $Matches[1] -replace '\s+#+$', ''
      $slug = ($title.ToLowerInvariant() -replace '[^\p{L}\p{M}\p{N}_ -]', '') -replace ' ', '-'
      [pscustomobject]@{ Start = $i; Title = $title; Slug = $slug }
    }
  }
)

if (!$Heading -and !$anchor) {
  $outputLines = @($sections | ForEach-Object { $lines[$_.Start] })
} else {
  $found = @($sections | Where-Object {
    if ($anchor) { $_.Slug -eq [Uri]::UnescapeDataString($anchor) }
    else { $_.Title -eq $Heading }
  })
  if ($found.Count -ne 1) { throw '未找到唯一章节，请仅传入文件路径查看标题。' }
  $start = $found[0].Start
  $next = $sections | Where-Object { $_.Start -gt $start } | Select-Object -First 1
  $end = if ($next) { $next.Start } else { $lines.Length }
  $outputLines = $lines[$start..($end - 1)]
}

# 尽量沿换行分页，只有单行过长时才在行内分开。
$content = ($outputLines -join [Environment]::NewLine).TrimEnd()
$limit = 1600
for ($number = 1; $number -le $Page; $number++) {
  if (!$content.Length) { throw '没有该页或文件中没有可选标题。' }
  $length = [Math]::Min($content.Length, $limit)
  if ($length -lt $content.Length) {
    $break = $content.LastIndexOf([char]10, $length - 1)
    if ($break -ge 0 -and $content.Substring($break + 1).Split([char]10, 2)[0].Length -le $limit) {
      $length = $break + 1
    }
    elseif ([char]::IsHighSurrogate($content[$length - 1])) { $length-- }
  }
  if ($number -eq $Page) {
    $content.Substring(0, $length).TrimEnd()
    if ($length -lt $content.Length) { "[本节未完，按需续读 -Page $($Page + 1)]" }
    break
  }
  $content = $content.Substring($length)
}
