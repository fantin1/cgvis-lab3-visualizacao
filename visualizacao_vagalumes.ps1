$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$inputPath = Join-Path $projectRoot 'data\firefly_data.csv'
$outputPath = Join-Path $projectRoot 'visualizacao_vagalumes.svg'
$culture = [System.Globalization.CultureInfo]::InvariantCulture

if (-not (Test-Path -LiteralPath $inputPath)) {
    throw "Input data file not found: $inputPath"
}

$rows = Import-Csv -LiteralPath $inputPath -Delimiter "`t"
if ($rows.Count -eq 0) {
    throw 'The input data file contains no records.'
}

$stateCounts = @(
    $rows |
        Group-Object -Property {
            $state = ([string]$_.stateProvince).Trim()
            if ([string]::IsNullOrWhiteSpace($state)) { 'Nao informado' } else { $state }
        } |
        Sort-Object -Property Count -Descending
)

$records = New-Object 'System.Collections.Generic.List[object]'
$invalidCoordinates = 0
foreach ($row in $rows) {
    [double]$latitude = 0
    [double]$longitude = 0
    $validLatitude = [double]::TryParse(
        [string]$row.decimalLatitude,
        [System.Globalization.NumberStyles]::Float,
        $culture,
        [ref]$latitude
    )
    $validLongitude = [double]::TryParse(
        [string]$row.decimalLongitude,
        [System.Globalization.NumberStyles]::Float,
        $culture,
        [ref]$longitude
    )

    if (-not $validLatitude -or -not $validLongitude -or
        $latitude -lt -90 -or $latitude -gt 90 -or
        $longitude -lt -180 -or $longitude -gt 180) {
        $invalidCoordinates++
        continue
    }

    $records.Add([pscustomobject]@{
        Latitude  = $latitude
        Longitude = $longitude
        Species   = ([string]$row.species).Trim()
        Rank      = ([string]$row.taxonRank).Trim().ToUpperInvariant()
        Category  = ''
        Color     = ''
    })
}

$minLongitude = -58.0
$maxLongitude = -32.0
$minLatitude = -34.0
$maxLatitude = -2.0
$visibleRecords = @($records | Where-Object {
    $_.Longitude -ge $minLongitude -and $_.Longitude -le $maxLongitude -and
    $_.Latitude -ge $minLatitude -and $_.Latitude -le $maxLatitude
})
$outsideMap = $records.Count - $visibleRecords.Count

$topSpecies = @(
    $visibleRecords |
        Where-Object { $_.Rank -eq 'SPECIES' -and -not [string]::IsNullOrWhiteSpace($_.Species) } |
        Group-Object -Property Species |
        Sort-Object -Property Count -Descending |
        Select-Object -First 5
)
if ($topSpecies.Count -ne 5) {
    throw 'Could not determine five species with identified records.'
}

$topColors = @('#D55E00', '#0072B2', '#009E73', '#CC79A7', '#E69F00')
$topColorBySpecies = @{}
for ($i = 0; $i -lt $topSpecies.Count; $i++) {
    $topColorBySpecies[$topSpecies[$i].Name] = $topColors[$i]
}

$otherColor = '#D8C3A5'
$unidentifiedColor = '#7A7A7A'
$otherCount = 0
$unidentifiedCount = 0
foreach ($record in $visibleRecords) {
    if ($record.Rank -ne 'SPECIES' -or [string]::IsNullOrWhiteSpace($record.Species)) {
        $record.Category = 'Nao identificada'
        $record.Color = $unidentifiedColor
        $unidentifiedCount++
    }
    elseif ($topColorBySpecies.ContainsKey($record.Species)) {
        $record.Category = $record.Species
        $record.Color = $topColorBySpecies[$record.Species]
    }
    else {
        $record.Category = 'Demais espécies'
        $record.Color = $otherColor
        $otherCount++
    }
}

# Natural Earth supplies the country outlines; the occurrence coordinates stay unchanged.
$mapUrl = 'https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_110m_admin_0_countries.geojson'
$map = Invoke-RestMethod -Uri $mapUrl -TimeoutSec 30

$svgWidth = 1420
$svgHeight = 850
$mapLeft = 50.0
$mapTop = 112.0
$mapWidth = 485.0
$mapHeight = 595.0
$legendLeft = 585.0
$legendTop = 185.0
$svg = New-Object System.Collections.Generic.List[string]

function Format-Number([double]$value) {
    return $value.ToString('0.##', $culture)
}

function Convert-LongitudeToX([double]$longitude) {
    return $mapLeft + (($longitude - $minLongitude) / ($maxLongitude - $minLongitude) * $mapWidth)
}

function Convert-LatitudeToY([double]$latitude) {
    return $mapTop + (($maxLatitude - $latitude) / ($maxLatitude - $minLatitude) * $mapHeight)
}

$svg.Add('<?xml version="1.0" encoding="UTF-8"?>')
$svg.Add("<svg xmlns=""http://www.w3.org/2000/svg"" width=""$svgWidth"" height=""$svgHeight"" viewBox=""0 0 $svgWidth $svgHeight"">")
$svg.Add('<title>Registros de vaga-lumes no Brasil</title>')
$svg.Add('<desc>Mapa dos registros georreferenciados. As cinco especies mais registradas tem cores distintas; outras especies sao bege e registros sem identificacao especifica sao cinza.</desc>')
$svg.Add('<style>text{font-family:Arial,Helvetica,sans-serif;fill:#25343a}.title{font-size:30px;font-weight:700}.subtitle{font-size:15px;fill:#52636a}.legend-title{font-size:18px;font-weight:700}.legend-text{font-size:14px}.state-text{font-size:12px}.small{font-size:12px;fill:#52636a}.grid-label{font-size:11px;fill:#718087}</style>')
$svg.Add('<rect width="100%" height="100%" fill="#ffffff"/>')
$svg.Add('<defs><clipPath id="map-clip"><rect x="' + (Format-Number $mapLeft) + '" y="' + (Format-Number $mapTop) + '" width="' + (Format-Number $mapWidth) + '" height="' + (Format-Number $mapHeight) + '"/></clipPath></defs>')
$svg.Add('<text class="title" x="50" y="52">Registros de vaga-lumes no Brasil</text>')
$svg.Add('<text class="subtitle" x="50" y="78">Cada ponto representa um registro georreferenciado; a cor indica a identifica&#231;&#227;o taxon&#244;mica.</text>')
$svg.Add('<text class="small" x="50" y="98">Exibidos: ' + $visibleRecords.Count.ToString('N0', $culture) + ' de ' + $records.Count.ToString('N0', $culture) + ' coordenadas v&#225;lidas</text>')
$svg.Add('<rect x="' + (Format-Number $mapLeft) + '" y="' + (Format-Number $mapTop) + '" width="' + (Format-Number $mapWidth) + '" height="' + (Format-Number $mapHeight) + '" fill="#EFF5F8"/>')

foreach ($longitude in -55, -50, -45, -40, -35) {
    $x = Convert-LongitudeToX $longitude
    $svg.Add('<line x1="' + (Format-Number $x) + '" y1="' + (Format-Number $mapTop) + '" x2="' + (Format-Number $x) + '" y2="' + (Format-Number ($mapTop + $mapHeight)) + '" stroke="#D8E1E4" stroke-width="1"/>')
    $svg.Add('<text class="grid-label" text-anchor="middle" x="' + (Format-Number $x) + '" y="' + (Format-Number ($mapTop + $mapHeight + 20)) + '">' + [math]::Abs($longitude) + '&#176;W</text>')
}
foreach ($latitude in -30, -25, -20, -15, -10, -5) {
    $y = Convert-LatitudeToY $latitude
    $svg.Add('<line x1="' + (Format-Number $mapLeft) + '" y1="' + (Format-Number $y) + '" x2="' + (Format-Number ($mapLeft + $mapWidth)) + '" y2="' + (Format-Number $y) + '" stroke="#D8E1E4" stroke-width="1"/>')
    $svg.Add('<text class="grid-label" text-anchor="end" x="' + (Format-Number ($mapLeft - 10)) + '" y="' + (Format-Number ($y + 4)) + '">' + [math]::Abs($latitude) + '&#176;S</text>')
}

$svg.Add('<g clip-path="url(#map-clip)">')
foreach ($feature in $map.features) {
    $polygons = New-Object 'System.Collections.Generic.List[object]'
    if ($feature.geometry.type -eq 'Polygon') {
        $polygons.Add($feature.geometry.coordinates)
    }
    elseif ($feature.geometry.type -eq 'MultiPolygon') {
        foreach ($polygon in $feature.geometry.coordinates) {
            $polygons.Add($polygon)
        }
    }
    else {
        continue
    }

    foreach ($polygon in $polygons) {
        foreach ($ring in $polygon) {
            $path = New-Object System.Text.StringBuilder
            $firstPoint = $true
            foreach ($point in $ring) {
                $x = Convert-LongitudeToX ([double]$point[0])
                $y = Convert-LatitudeToY ([double]$point[1])
                if ($firstPoint) {
                    [void]$path.Append('M ' + (Format-Number $x) + ' ' + (Format-Number $y))
                    $firstPoint = $false
                }
                else {
                    [void]$path.Append(' L ' + (Format-Number $x) + ' ' + (Format-Number $y))
                }
            }
            if (-not $firstPoint) {
                [void]$path.Append(' Z')
                $fill = if ($feature.properties.ADMIN -eq 'Brazil') { '#E8EFE4' } else { '#F5F3EE' }
                $svg.Add('<path d="' + $path.ToString() + '" fill="' + $fill + '" stroke="#AEBAB6" stroke-width="0.8" fill-rule="evenodd"/>')
            }
        }
    }
}

$pointLayers = @(
    [pscustomobject]@{ Category = 'Nao identificada'; Opacity = '0.55'; Radius = '2.5' }
    [pscustomobject]@{ Category = 'Demais espécies'; Opacity = '0.48'; Radius = '2.5' }
)
foreach ($species in $topSpecies) {
    $pointLayers += [pscustomobject]@{ Category = $species.Name; Opacity = '0.9'; Radius = '2.5' }
}
foreach ($layer in $pointLayers) {
    foreach ($record in $visibleRecords) {
        if ($record.Category -ne $layer.Category) {
            continue
        }
        $x = Convert-LongitudeToX $record.Longitude
        $y = Convert-LatitudeToY $record.Latitude
        $svg.Add('<circle cx="' + (Format-Number $x) + '" cy="' + (Format-Number $y) + '" r="' + $layer.Radius + '" fill="' + $record.Color + '" fill-opacity="' + $layer.Opacity + '"/>')
    }
}
$svg.Add('</g>')
$svg.Add('<rect x="' + (Format-Number $mapLeft) + '" y="' + (Format-Number $mapTop) + '" width="' + (Format-Number $mapWidth) + '" height="' + (Format-Number $mapHeight) + '" fill="none" stroke="#718087" stroke-width="1"/>')

$svg.Add('<text class="legend-title" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number $legendTop) + '">Esp&#233;cies com mais registros</text>')
$legendY = $legendTop + 40
for ($i = 0; $i -lt $topSpecies.Count; $i++) {
    $speciesName = [System.Security.SecurityElement]::Escape($topSpecies[$i].Name)
    $speciesCount = $topSpecies[$i].Count.ToString('N0', $culture)
    $svg.Add('<circle cx="' + (Format-Number ($legendLeft + 8)) + '" cy="' + (Format-Number ($legendY - 5)) + '" r="5" fill="' + $topColors[$i] + '"/>')
    $svg.Add('<text class="legend-text" x="' + (Format-Number ($legendLeft + 24)) + '" y="' + (Format-Number $legendY) + '"><tspan font-style="italic">' + $speciesName + '</tspan><tspan> (' + $speciesCount + ')</tspan></text>')
    $legendY += 34
}
$legendY += 16
$svg.Add('<text class="legend-title" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number $legendY) + '">Demais registros</text>')
$legendY += 36
$svg.Add('<circle cx="' + (Format-Number ($legendLeft + 8)) + '" cy="' + (Format-Number ($legendY - 5)) + '" r="5" fill="' + $otherColor + '"/>')
$svg.Add('<text class="legend-text" x="' + (Format-Number ($legendLeft + 24)) + '" y="' + (Format-Number $legendY) + '">Demais esp&#233;cies (' + $otherCount.ToString('N0', $culture) + ')</text>')
$legendY += 34
$svg.Add('<circle cx="' + (Format-Number ($legendLeft + 8)) + '" cy="' + (Format-Number ($legendY - 5)) + '" r="5" fill="' + $unidentifiedColor + '"/>')
$svg.Add('<text class="legend-text" x="' + (Format-Number ($legendLeft + 24)) + '" y="' + (Format-Number $legendY) + '">N&#227;o identificadas (' + $unidentifiedCount.ToString('N0', $culture) + ')</text>')

$noteY = $legendY + 68
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number $noteY) + '">Pontos coincidentes podem se sobrepor.</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 20)) + '">Cinza indica identifica&#231;&#227;o somente at&#233; g&#234;nero</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 37)) + '">ou sem esp&#233;cie informada.</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 62)) + '">O CSV nao identifica o bioma; nao foi aplicado</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 79)) + '">filtro espacial pelo limite da Mata Atlantica.</text>')

$stateChartCenterX = 1010.0
$stateChartCenterY = 375.0
$stateChartRadius = 123.0
$stateLegendX = 1155.0
$stateLegendY = 225.0
$statePalette = @(
    '#1B9E77', '#D95F02', '#7570B3', '#E7298A', '#66A61E',
    '#E6AB02', '#A6761D', '#1F78B4', '#B2DF8A', '#FB9A99',
    '#CAB2D6', '#FDBF6F', '#B15928', '#8DD3C7', '#BC80BD'
)
$stateTotal = 0
foreach ($state in $stateCounts) {
    $stateTotal += $state.Count
}

$svg.Add('<text class="legend-title" x="885" y="185">Registros por estado</text>')
$stateStartAngle = -90.0
for ($i = 0; $i -lt $stateCounts.Count; $i++) {
    $state = $stateCounts[$i]
    $sliceAngle = 360.0 * $state.Count / $stateTotal
    $endAngle = $stateStartAngle + $sliceAngle
    $startRadians = $stateStartAngle * [math]::PI / 180.0
    $endRadians = $endAngle * [math]::PI / 180.0
    $startX = $stateChartCenterX + $stateChartRadius * [math]::Cos($startRadians)
    $startY = $stateChartCenterY + $stateChartRadius * [math]::Sin($startRadians)
    $endX = $stateChartCenterX + $stateChartRadius * [math]::Cos($endRadians)
    $endY = $stateChartCenterY + $stateChartRadius * [math]::Sin($endRadians)
    $largeArc = if ($sliceAngle -gt 180.0) { 1 } else { 0 }
    $sliceColor = $statePalette[$i % $statePalette.Count]
    $slicePath = 'M ' + (Format-Number $stateChartCenterX) + ' ' + (Format-Number $stateChartCenterY) +
        ' L ' + (Format-Number $startX) + ' ' + (Format-Number $startY) +
        ' A ' + (Format-Number $stateChartRadius) + ' ' + (Format-Number $stateChartRadius) +
        ' 0 ' + $largeArc + ' 1 ' + (Format-Number $endX) + ' ' + (Format-Number $endY) + ' Z'
    $stateName = [System.Security.SecurityElement]::Escape($state.Name)
    $stateCountText = $state.Count.ToString('N0', $culture)
    $statePercent = (100.0 * $state.Count / $stateTotal).ToString('0.0', $culture)
    $svg.Add('<path d="' + $slicePath + '" fill="' + $sliceColor + '" stroke="#ffffff" stroke-width="1.5"><title>' + $stateName + ': ' + $stateCountText + ' (' + $statePercent + '%)</title></path>')
    $svg.Add('<rect x="' + (Format-Number $stateLegendX) + '" y="' + (Format-Number ($stateLegendY - 9)) + '" width="11" height="11" rx="2" fill="' + $sliceColor + '"/>')
    $svg.Add('<text class="state-text" x="' + (Format-Number ($stateLegendX + 18)) + '" y="' + (Format-Number $stateLegendY) + '">' + $stateName + ' (' + $stateCountText + ', ' + $statePercent + '%)</text>')
    $stateLegendY += 22
    $stateStartAngle = $endAngle
}

$footer = 'Registros de esp&#233;cimes preservados; os pontos n&#227;o representam abund&#226;ncia na natureza.'
$svg.Add('<text class="small" x="50" y="825">' + $footer + '</text>')
$svg.Add('<text class="small" text-anchor="end" x="1395" y="825">Base cartografica: Natural Earth.</text>')
$svg.Add('</svg>')

Set-Content -LiteralPath $outputPath -Value ($svg -join [Environment]::NewLine) -Encoding UTF8

Write-Output "Visualization saved to: $outputPath"
Write-Output "Records plotted: $($visibleRecords.Count); invalid coordinates: $invalidCoordinates; outside map extent: $outsideMap."
