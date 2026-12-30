<# 检查按需读取不会带出其他章节，临时样例仅写入忽略目录。 #>
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$reader = Join-Path $PSScriptRoot 'read_ai_section.ps1'
$fixture = ".dart_tool/ai-section-$([Guid]::NewGuid().ToString('N')).md"
$file = Join-Path $repo $fixture
[void][IO.Directory]::CreateDirectory((Split-Path $file))

function Assert-SectionRejected([hashtable]$Params) {
  try {
    $null = & $reader @Params
  } catch {
    return
  }
  throw "应拒绝的输入被接受 $($Params | ConvertTo-Json -Compress)"
}

try {
  $sample = @'
# 索引
开头不用读。
## UI、状态与组件
只返回本节。
~~~text
## 示例标题
~~~
### 输入方式
子节单独读取。
## 其他
无关内容。
## 重名
## 重名
## 长节
'@
  $newline = [Environment]::NewLine
  $prefix = '## 长节' + $newline
  $longLine = '甲' * (1599 - $prefix.Length) + '📖' + '乙' * 100
  [IO.File]::WriteAllText($file, $sample + $newline + $longLine + $newline + '## 结束')
  $index = & $reader -Path $fixture
  if ($index -match '示例标题|不用读|无关内容' -or $index -notmatch '### 输入方式') { throw '目录泄露正文或漏掉标题' }
  $one = & $reader -Path $fixture -Heading 'UI、状态与组件'
  $viaAnchor = & $reader "$fixture#ui状态与组件"
  if ($one -ne $viaAnchor -or $one -notmatch '只返回本节' -or $one -notmatch '## 示例标题' -or $one -match '输入方式|无关内容|开头') {
    throw '标题、代码围栏或章节边界不匹配'
  }
  if ((& $reader $fixture '输入方式') -ne ('### 输入方式' + $newline + '子节单独读取。')) { throw '子节定位失败' }
  $first = & $reader $fixture '长节'
  $second = & $reader $fixture '长节' -Page 2
  if ($first[1] -notmatch '-Page 2' -or !$second.StartsWith('📖') -or
      ($first[0] + $second) -ne ($prefix + $longLine)) { throw '长节续读缺失或重复' }
  Assert-SectionRejected @{ Path = $fixture; Heading = '不存在' }
  Assert-SectionRejected @{ Path = $fixture; Heading = '重名' }
  Assert-SectionRejected @{ Path = $fixture; Heading = '输入方式'; Page = 2 }
  Assert-SectionRejected @{ Path = 'pubspec.yaml' }
  Write-Output 'PASS 标题索引、单节、子节、锚点、代码围栏、分页及错误处理'
} finally {
  if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
}
