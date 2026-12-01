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
        Color     = '#0072B2'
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

function Get-DistanceKilometers {
    param(
        [double]$Latitude1,
        [double]$Longitude1,
        [double]$Latitude2,
        [double]$Longitude2
    )

    $radians = [math]::PI / 180.0
    $lat1 = $Latitude1 * $radians
    $lat2 = $Latitude2 * $radians
    $deltaLat = ($Latitude2 - $Latitude1) * $radians
    $deltaLon = ($Longitude2 - $Longitude1) * $radians
    $a = [math]::Pow([math]::Sin($deltaLat / 2.0), 2) +
        [math]::Cos($lat1) * [math]::Cos($lat2) *
        [math]::Pow([math]::Sin($deltaLon / 2.0), 2)
    $a = [math]::Min(1.0, [math]::Max(0.0, $a))

    return 6371.0088 * 2.0 * [math]::Atan2([math]::Sqrt($a), [math]::Sqrt(1.0 - $a))
}

$clusterRadiusKm = 5.0
$plotClusters = New-Object 'System.Collections.Generic.List[object]'
foreach ($record in $visibleRecords) {
    $nearestCluster = $null
    $nearestCenterDistance = [double]::PositiveInfinity
    foreach ($cluster in $plotClusters) {
        $maxMemberDistance = 0.0
        foreach ($member in $cluster.Members) {
            $memberDistance = Get-DistanceKilometers `
                -Latitude1 $record.Latitude -Longitude1 $record.Longitude `
                -Latitude2 $member.Latitude -Longitude2 $member.Longitude
            $maxMemberDistance = [math]::Max($maxMemberDistance, $memberDistance)
            if ($maxMemberDistance -gt $clusterRadiusKm) {
                break
            }
        }

        if ($maxMemberDistance -le $clusterRadiusKm) {
            $centerDistance = Get-DistanceKilometers `
                -Latitude1 $record.Latitude -Longitude1 $record.Longitude `
                -Latitude2 $cluster.Latitude -Longitude2 $cluster.Longitude
            if ($centerDistance -lt $nearestCenterDistance) {
                $nearestCluster = $cluster
                $nearestCenterDistance = $centerDistance
            }
        }
    }

    if ($null -eq $nearestCluster) {
        $members = New-Object 'System.Collections.Generic.List[object]'
        $members.Add($record)
        $plotClusters.Add([pscustomobject]@{
            Latitude  = $record.Latitude
            Longitude = $record.Longitude
            Color     = $record.Color
            Count     = 1
            Members   = $members
        })
    }
    else {
        $previousCount = $nearestCluster.Count
        $nearestCluster.Latitude = (($nearestCluster.Latitude * $previousCount) + $record.Latitude) / ($previousCount + 1)
        $nearestCluster.Longitude = (($nearestCluster.Longitude * $previousCount) + $record.Longitude) / ($previousCount + 1)
        $nearestCluster.Count++
        $nearestCluster.Members.Add($record)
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
$svg.Add('<desc>Mapa de registros georreferenciados com circulos agrupados por proximidade, raio proporcional a quantidade e opacidade de 20%. Grafico de setores com registros por estado.</desc>')
$svg.Add('<style>text{font-family:Arial,Helvetica,sans-serif;fill:#25343a}.title{font-size:30px;font-weight:700}.subtitle{font-size:15px;fill:#52636a}.legend-title{font-size:18px;font-weight:700}.legend-text{font-size:14px}.state-text{font-size:12px}.small{font-size:12px;fill:#52636a}.grid-label{font-size:11px;fill:#718087}</style>')
$svg.Add('<rect width="100%" height="100%" fill="#ffffff"/>')
$svg.Add('<defs><clipPath id="map-clip"><rect x="' + (Format-Number $mapLeft) + '" y="' + (Format-Number $mapTop) + '" width="' + (Format-Number $mapWidth) + '" height="' + (Format-Number $mapHeight) + '"/></clipPath></defs>')
$svg.Add('<text class="title" x="50" y="52">Registros de vaga-lumes no Brasil</text>')
$svg.Add('<text class="subtitle" x="50" y="78">Registros georreferenciados; opacidade de 20% para destacar sobreposi&#231;&#245;es.</text>')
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

foreach ($cluster in $plotClusters) {
    $x = Convert-LongitudeToX $cluster.Longitude
    $y = Convert-LatitudeToY $cluster.Latitude
    $radius = 2.5
    if ($cluster.Count -gt 1) {
        $radius = [math]::Min(12.0, 2.5 + (2.0 * [math]::Sqrt($cluster.Count - 1)))
    }
    if ($cluster.Count -gt 1) {
        $label = $cluster.Count.ToString('N0', $culture) + ' registros agrupados em ate 5 km'
    }
    else {
        $label = 'Um registro'
    }
    $svg.Add('<circle cx="' + (Format-Number $x) + '" cy="' + (Format-Number $y) + '" r="' + (Format-Number $radius) + '" fill="' + $cluster.Color + '" fill-opacity="0.2"><title>' + $label + '</title></circle>')
}
$svg.Add('</g>')
$svg.Add('<rect x="' + (Format-Number $mapLeft) + '" y="' + (Format-Number $mapTop) + '" width="' + (Format-Number $mapWidth) + '" height="' + (Format-Number $mapHeight) + '" fill="none" stroke="#718087" stroke-width="1"/>')

$svg.Add('<text class="legend-title" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number $legendTop) + '">Registros georreferenciados</text>')
$svg.Add('<circle cx="' + (Format-Number ($legendLeft + 8)) + '" cy="220" r="5" fill="#0072B2"/>')
$svg.Add('<text class="legend-text" x="' + (Format-Number ($legendLeft + 24)) + '" y="225">' + $visibleRecords.Count.ToString('N0', $culture) + ' registros</text>')
$noteY = $legendTop + 400
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number $noteY) + '">Circulos maiores agrupam registros a ate 5 km;</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 17)) + '">o tamanho representa a quantidade agrupada.</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 42)) + '">A opacidade de cada circulo e de 20%.</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 67)) + '">O CSV nao identifica o bioma; nao foi aplicado</text>')
$svg.Add('<text class="small" x="' + (Format-Number $legendLeft) + '" y="' + (Format-Number ($noteY + 84)) + '">filtro espacial pelo limite da Mata Atlantica.</text>')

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
