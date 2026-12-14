# Yomi book cutter
# Gets your book (.pdf, or a .zip of PDFs) ready for the Yomi Store on GitHub.
# It only READS your file. It writes a new folder "yomi-upload" on your Desktop.
# No admin needed. Nothing is uploaded by this script.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.IO.Compression.FileSystem

$dlg = New-Object System.Windows.Forms.OpenFileDialog
$dlg.Title = 'Pick your book (.pdf or .zip)'
$dlg.Filter = 'Book (*.pdf;*.zip)|*.pdf;*.zip'
if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { Write-Host 'Cancelled.'; return }
$src = Get-Item -LiteralPath $dlg.FileName

$title = Read-Host "Book title as it should show in Yomi (press Enter for: $($src.BaseName))"
if ([string]::IsNullOrWhiteSpace($title)) { $title = $src.BaseName }

# New output folder on the Desktop (never overwrites an existing one)
$desk = [Environment]::GetFolderPath('Desktop')
$out = Join-Path $desk 'yomi-upload'
$k = 2
while (Test-Path -LiteralPath $out) { $out = Join-Path $desk "yomi-upload-$k"; $k++ }
New-Item -ItemType Directory -Path $out | Out-Null

$PART = 20MB          # each piece is 20 MB (GitHub's website takes files up to 25 MB)
$PER_BATCH = 45       # files per upload folder (about 900 MB each)
$tmp = $null
$natural = { [regex]::Replace($_.Name, '\d+', { param($m) $m.Value.PadLeft(10, '0') }) }

if ($src.Extension -ieq '.zip') {
  $tmp = Join-Path $env:TEMP ('yomi-unzip-' + [guid]::NewGuid().ToString('N'))
  Write-Host 'Unzipping (can take a few minutes for a big file)...'
  [IO.Compression.ZipFile]::ExtractToDirectory($src.FullName, $tmp)
  $pdfs = @(Get-ChildItem -LiteralPath $tmp -Recurse -File -Filter *.pdf |
    Where-Object { $_.FullName -notmatch '__MACOSX' -and -not $_.Name.StartsWith('._') } |
    Sort-Object $natural)
} else {
  $pdfs = @($src)
}
if ($pdfs.Count -eq 0) { Write-Host 'No PDF found in that file.'; return }

$books = New-Object System.Collections.Generic.List[object]
$batch = 1; $inBatch = 0
$buf = New-Object byte[] $PART
$stamp = (Get-Date).ToString('yyMMddHHmm')

for ($i = 0; $i -lt $pdfs.Count; $i++) {
  $pdf = $pdfs[$i]
  $id = 'b' + $stamp + '-' + ($i + 1)
  $parts = New-Object System.Collections.Generic.List[string]
  $fs = [IO.File]::OpenRead($pdf.FullName)
  try {
    $size = $fs.Length; $n = 0; $done = 0
    while ($true) {
      $got = 0
      while ($got -lt $PART) { $r = $fs.Read($buf, $got, $PART - $got); if ($r -le 0) { break }; $got += $r }
      if ($got -eq 0) { break }
      if ($inBatch -ge $PER_BATCH) { $batch++; $inBatch = 0 }
      $dir = Join-Path $out ("upload {0}" -f $batch)
      if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
      $n++
      $name = '{0}-{1:D3}.bin' -f $id, $n
      $w = [IO.File]::Create((Join-Path $dir $name))
      try { $w.Write($buf, 0, $got) } finally { $w.Close() }
      $parts.Add($name); $inBatch++; $done += $got
      Write-Progress -Activity ("Cutting {0} ({1} of {2})" -f $pdf.Name, ($i + 1), $pdfs.Count) -PercentComplete ([int](100 * $done / [math]::Max(1, $size)))
      if ($got -lt $PART) { break }
    }
  } finally { $fs.Close() }

  $entry = [ordered]@{ id = $id; title = $title; size = $size; partSize = $PART; parts = $parts.ToArray() }
  if ($pdfs.Count -gt 1) {
    $entry.title = $pdf.BaseName
    $entry.series = $title
    $entry.vol = $i + 1
  }
  $books.Add($entry)
}
Write-Progress -Activity 'Cutting' -Completed

# The list for the Store goes in its own folder: upload it LAST
$catDir = Join-Path $out 'upload LAST'
New-Item -ItemType Directory -Path $catDir | Out-Null
# Keep books that are already in the Store (adds the new one to the existing list)
$all = New-Object System.Collections.Generic.List[object]
try {
  $cur = Invoke-RestMethod -Uri ('https://raw.githubusercontent.com/ice11111111111/yomi-books/main/catalog.json?t=' + [guid]::NewGuid()) -UseBasicParsing -ErrorAction Stop
  foreach ($b in @($cur.books)) { if ($b) { $all.Add($b) } }
  if ($all.Count) { Write-Host ("Keeping {0} book(s) already in the Store." -f $all.Count) }
} catch { }
foreach ($b in $books) { $all.Add($b) }
$json = [ordered]@{ books = $all.ToArray() } | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText((Join-Path $catDir 'catalog.json'), $json, (New-Object System.Text.UTF8Encoding($false)))

# Remove only the temporary unzip copy this script made
if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Recurse -Force }

Write-Host ''
Write-Host "Done! Folder: $out"
Write-Host ("{0} book file(s), {1} upload folder(s) + 'upload LAST'." -f $pdfs.Count, $batch)
Start-Process explorer.exe $out
