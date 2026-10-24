# Overlay "En écoute" Deezer pour OBS

*Créé par **Kryzh**. Libre de partage et de modification, merci de garder le crédit !*

Rien à installer : tout passe par PowerShell, déjà présent dans Windows 10/11.

## À chaque stream
1. Double-clique sur **`lancer.bat`**.
   - Si Windows affiche "Windows a protégé votre ordinateur" : clique sur **Informations complémentaires → Exécuter quand même** (une seule fois).
2. Laisse la fenêtre ouverte pendant le stream.
3. Lance ta musique sur Deezer (application ou site web).

## Dans OBS (une seule fois)
- **Sources → + → Navigateur**
  - Décoche "Fichier local"
  - URL : `http://localhost:8765`
  - Largeur : `480` — Hauteur : `140`
  - Coche "Actualiser le navigateur quand la scène devient active"
- Place la source où tu veux sur ta scène.

La carte (pochette, titre, artiste, barre de progression) apparaît quand une musique joue et se cache toute seule en pause.

La pochette et la durée sont récupérées sur Deezer à chaque morceau. Avec Deezer dans Firefox, la barre est une estimation : si tu avances dans le morceau à la main, elle se recale seulement au morceau suivant.

**Important :** ouvre toujours l'adresse `http://localhost:8765`, jamais le fichier `overlay.html` directement (sinon page blanche).

**Alternative :** une source **Texte (GDI+)** avec "Lire à partir d'un fichier" → `now_playing.txt` (dans le dossier).

## Personnaliser
- Couleurs, police, taille de pochette : en haut de `overlay.html` (section "Personnalisation rapide").
- Réglages (port, navigateurs acceptés…) : en haut de `deezer_overlay.ps1` (ouvre-le avec le Bloc-notes).
- Si une autre appli (YouTube dans Chrome…) s'affiche à la place de Deezer web : mets `$AccepterNavigateur = $false` et utilise l'application Deezer.

## Problèmes
- **Rien ne s'affiche** : vérifie que la fenêtre affiche bien `> Artiste - Titre` quand la musique change.
- **Erreur de port** : change `$Port` dans `deezer_overlay.ps1` et l'URL dans OBS.

---
*Deezer Overlay par Kryzh, octobre 2026.*
