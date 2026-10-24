# =====================================================================
#  Deezer Overlay  -  par Kryzh  (octobre 2026)
#  Libre de partage et de modification, merci de garder ce crédit.
# ---------------------------------------------------------------------
#  Deezer Now Playing -> Overlay OBS   (version sans installation)
#  Lit la musique en cours via les contrôles média de Windows
#  (application Deezer ou Deezer dans le navigateur) et sert la page
#  http://localhost:8765 à ajouter dans OBS comme source "Navigateur".
# =====================================================================

# ---------------- RÉGLAGES ----------------
$Port = 8765
$Intervalle = 1000          # millisecondes entre deux vérifications
# $true  = accepte aussi un navigateur (pour Deezer web)
# $false = uniquement l'application Deezer
$AccepterNavigateur = $true
$Navigateurs = @('chrome', 'msedge', 'firefox', 'opera', 'brave', 'vivaldi')
$FormatTexte = '{0} - {1}'  # {0} = artiste, {1} = titre (pour now_playing.txt)
$PochetteDeezer = $true     # récupère la pochette HD et la durée sur Deezer
# ------------------------------------------

$ErrorActionPreference = 'Stop'
$Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path
$FichierTexte = Join-Path $Dossier 'now_playing.txt'
$Utf8 = New-Object System.Text.UTF8Encoding($false)
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
$null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]

# Petite fonction pour "attendre" les opérations asynchrones de Windows
$AsTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

function Attendre($operation, [Type]$type) {
    $tache = $AsTask.MakeGenericMethod($type).Invoke($null, @($operation))
    $null = $tache.Wait(5000)
    return $tache.Result
}

function Ecrire-Texte([string]$texte) {
    try { [System.IO.File]::WriteAllText($FichierTexte, $texte, $Utf8) } catch {}
}

function Est-EnLecture($session) {
    return $session.GetPlaybackInfo().PlaybackStatus.ToString() -eq 'Playing'
}

# ---------- Choix de la session média ----------
$script:ListeApps = ''

function Choisir-Session {
    $deezer = $null; $nav = $null; $autre = $null
    $noms = @()
    foreach ($s in $script:Manager.GetSessions()) {
        $app = ([string]$s.SourceAppUserModelId).ToLower()
        $enLecture = Est-EnLecture $s
        $noms += ("{0} ({1})" -f $s.SourceAppUserModelId, $(if ($enLecture) { 'lecture' } else { 'pause' }))
        if ($app -like '*deezer*') {
            if (-not $deezer) { $deezer = $s }
        }
        elseif ($AccepterNavigateur -and $enLecture) {
            $estNav = $false
            foreach ($n in $Navigateurs) { if ($app -like "*$n*") { $estNav = $true; break } }
            if ($estNav -and -not $nav) { $nav = $s }
            # Firefox et certains navigateurs ont un nom bizarre (ex: 308046B0AF4A39CB)
            elseif (-not $autre) { $autre = $s }
        }
    }

    $liste = $noms -join ', '
    if ($liste -ne $script:ListeApps) {
        $script:ListeApps = $liste
        if ($liste) { Write-Host "  Applis média détectées : $liste" -ForegroundColor DarkGray }
        else { Write-Host '  Aucune appli média détectée (lance une musique)' -ForegroundColor DarkGray }
    }

    if ($deezer) { return $deezer }
    if ($nav) { return $nav }
    return $autre
}

# ---------- Pochette ----------
function Lire-Pochette($thumb) {
    if (-not $thumb) { return $null }
    try {
        $flux = Attendre ($thumb.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
        $net = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($flux)
        $ms = New-Object System.IO.MemoryStream
        $net.CopyTo($ms)
        $net.Dispose()
        if ($ms.Length -eq 0) { return $null }
        return , $ms.ToArray()
    } catch { return $null }
}

function Chercher-Deezer([string]$artiste, [string]$titre) {
    # Renvoie @{ cover = <bytes>; duree = <secondes> } ou $null
    $artiste1 = ($artiste -split ',')[0].Trim()
    $titreCourt = ($titre -replace '\s*[\(\[].*?[\)\]]', '').Trim()
    $requetes = @(
        ('artist:"{0}" track:"{1}"' -f $artiste1, $titre),
        ('artist:"{0}" track:"{1}"' -f $artiste1, $titreCourt),
        ('{0} {1}' -f $artiste1, $titreCourt)
    )
    foreach ($q in $requetes) {
        try {
            $url = 'https://api.deezer.com/search?limit=1&q=' + [uri]::EscapeDataString($q)
            $res = Invoke-RestMethod -Uri $url -TimeoutSec 4 -UseBasicParsing
            if ($res.data -and $res.data.Count -gt 0) {
                $piste = $res.data[0]
                $img = $null
                $lien = $piste.album.cover_big
                if ($lien) {
                    $wc = New-Object System.Net.WebClient
                    $img = $wc.DownloadData($lien)
                    $wc.Dispose()
                }
                return @{ cover = $img; duree = [double]$piste.duration }
            }
        } catch {}
    }
    return $null
}

# ---------- État partagé ----------
$script:Etat = [ordered]@{ playing = $false; title = ''; artist = ''; album = ''; version = 0 }
$script:Pochette = $null
$script:DerniereCle = $null
$script:DernierMorceau = $null
$script:EssaisPochette = 0
$script:Position = 0.0
$script:Duree = 0.0
$script:DureeDeezer = 0.0
$script:DernierTick = [DateTime]::Now

function Nouvelle-Version { $script:Etat.version = [int]$script:Etat.version + 1 }

function Lire-Timeline($session, [bool]$joue) {
    # Position/durée fournies par Windows (souvent dispo avec l'appli Deezer, pas toujours avec Firefox)
    try {
        $tl = $session.GetTimelineProperties()
        $fin = $tl.EndTime.TotalSeconds
        if ($fin -gt 1) {
            $pos = $tl.Position.TotalSeconds
            if ($joue -and $tl.LastUpdatedTime.Year -gt 2000) {
                $pos += ([DateTimeOffset]::Now - $tl.LastUpdatedTime).TotalSeconds
            }
            return @{ pos = [Math]::Min($pos, $fin); fin = $fin }
        }
    } catch {}
    return $null
}

function Mettre-A-Jour {
    $maintenant = [DateTime]::Now
    $dt = ($maintenant - $script:DernierTick).TotalSeconds
    $script:DernierTick = $maintenant

    $session = Choisir-Session
    $joue = $false; $titre = ''; $artiste = ''; $album = ''; $thumb = $null
    if ($session) {
        $p = Attendre ($session.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        $joue = Est-EnLecture $session
        if ($p) {
            $titre = [string]$p.Title
            $artiste = [string]$p.Artist
            $album = [string]$p.AlbumTitle
            $thumb = $p.Thumbnail
        }
    }

    $morceau = "$artiste|$titre"
    $nouveau = $false

    if ($titre -and $morceau -ne $script:DernierMorceau) {
        # Nouveau morceau
        $nouveau = $true
        $script:DernierMorceau = $morceau
        $script:Position = 0.0
        $script:DureeDeezer = 0.0
        $script:Pochette = $null
        $script:EssaisPochette = 0
        if ($PochetteDeezer) {
            $infoDz = Chercher-Deezer $artiste $titre
            if ($infoDz) {
                $script:Pochette = $infoDz.cover
                $script:DureeDeezer = $infoDz.duree
            }
        }
        if (-not $script:Pochette) { $script:Pochette = Lire-Pochette $thumb }
    }
    elseif (-not $titre) {
        $script:DernierMorceau = $null
        $script:Pochette = $null
        $script:Position = 0.0
        $script:DureeDeezer = 0.0
    }
    elseif ($joue) {
        $script:Position += $dt
    }

    # La pochette Windows arrive parfois un peu après le titre : on réessaie
    if ($titre -and -not $script:Pochette -and $script:EssaisPochette -lt 5 -and -not $nouveau) {
        $script:EssaisPochette++
        $script:Pochette = Lire-Pochette $thumb
        if ($script:Pochette) { Nouvelle-Version }
    }

    # Progression : Windows en priorité, sinon estimation avec la durée Deezer
    $script:Duree = 0.0
    if ($session -and $titre) {
        $tl = Lire-Timeline $session $joue
        if ($tl) {
            $script:Position = $tl.pos
            $script:Duree = $tl.fin
        } elseif ($script:DureeDeezer -gt 0) {
            $script:Duree = $script:DureeDeezer
            if ($script:Position -gt $script:Duree) { $script:Position = $script:Duree }
        }
    }

    $cle = "$joue|$morceau"
    if ($cle -eq $script:DerniereCle) { return }
    $script:DerniereCle = $cle

    $enCours = $joue -and [bool]$titre
    $script:Etat.playing = $enCours
    $script:Etat.title = $titre
    $script:Etat.artist = $artiste
    $script:Etat.album = $album
    Nouvelle-Version

    if ($enCours) {
        Ecrire-Texte ($FormatTexte -f $artiste, $titre)
        if ($nouveau) { Write-Host ("  > {0} - {1}" -f $artiste, $titre) -ForegroundColor Magenta }
    } else {
        Ecrire-Texte ''
    }
}

# ---------- Serveur web ----------
function Repondre($ctx, [int]$code, [byte[]]$corps, [string]$type) {
    $r = $ctx.Response
    $r.StatusCode = $code
    $r.ContentType = $type
    $r.Headers.Add('Cache-Control', 'no-store')
    $r.Headers.Add('Access-Control-Allow-Origin', '*')
    if ($corps -and $corps.Length -gt 0) {
        $r.ContentLength64 = $corps.Length
        $r.OutputStream.Write($corps, 0, $corps.Length)
    }
    $r.Close()
}

function Traiter($ctx) {
    $chemin = $ctx.Request.Url.AbsolutePath
    switch ($chemin) {
        { $_ -in '/', '/overlay.html' } {
            $html = [System.IO.File]::ReadAllBytes((Join-Path $Dossier 'overlay.html'))
            Repondre $ctx 200 $html 'text/html; charset=utf-8'
        }
        '/now' {
            $donnees = [ordered]@{}
            foreach ($k in $script:Etat.Keys) { $donnees[$k] = $script:Etat[$k] }
            $donnees.cover = [bool]$script:Pochette
            $donnees.position = [Math]::Round($script:Position, 2)
            $donnees.duration = [Math]::Round($script:Duree, 2)
            $json = $donnees | ConvertTo-Json -Compress
            Repondre $ctx 200 $Utf8.GetBytes($json) 'application/json; charset=utf-8'
        }
        '/cover' {
            $img = $script:Pochette
            if ($img) {
                $type = if ($img[0] -eq 0x89 -and $img[1] -eq 0x50) { 'image/png' } else { 'image/jpeg' }
                Repondre $ctx 200 $img $type
            } else {
                Repondre $ctx 404 $null 'text/plain'
            }
        }
        default { Repondre $ctx 404 $null 'text/plain' }
    }
}

# ---------- Démarrage ----------
$Host.UI.RawUI.WindowTitle = 'Deezer Overlay par Kryzh'
$script:Manager = Attendre ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
try {
    $listener.Start()
} catch {
    Write-Host "Impossible de démarrer sur le port $Port (déjà utilisé ?). Change `$Port en haut du fichier." -ForegroundColor Red
    exit 1
}

Write-Host ''
Write-Host '  ======================================' -ForegroundColor DarkMagenta
Write-Host '         Deezer Overlay  -  par Kryzh' -ForegroundColor Magenta
Write-Host '  ======================================' -ForegroundColor DarkMagenta
Write-Host ''
Write-Host "  Overlay prêt : http://localhost:$Port" -ForegroundColor Green
Write-Host '  (ouvre cette adresse, pas le fichier overlay.html)'
Write-Host '  Laisse cette fenêtre ouverte pendant le stream (ferme-la pour arrêter).'
Write-Host ''

$prochain = [DateTime]::MinValue
$tacheRequete = $listener.GetContextAsync()
try {
    while ($true) {
        if ($tacheRequete.Wait(100)) {
            try { Traiter $tacheRequete.Result } catch {}
            $tacheRequete = $listener.GetContextAsync()
        }
        if ([DateTime]::Now -ge $prochain) {
            $prochain = [DateTime]::Now.AddMilliseconds($Intervalle)
            try { Mettre-A-Jour } catch { Write-Host ("  Erreur : " + $_.Exception.Message) -ForegroundColor Yellow }
        }
    }
}
finally {
    Ecrire-Texte ''
    $listener.Stop()
}
