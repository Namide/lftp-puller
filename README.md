# lftp-sync

Conteneur Docker léger qui copie périodiquement le contenu d’un dossier FTP ou FTPS vers un dossier local, grâce à [LFTP](https://lftp.yar.ru/) et [Supercronic](https://github.com/aptible/supercronic).

## Fonctionnalités

- synchronisation descendante uniquement : **serveur → ordinateur** ;
- reprise des transferts interrompus et téléchargements parallèles ;
- planification cron, sans décalage lié à l’heure de démarrage du conteneur ;
- FTP ou FTPS explicite (`AUTH TLS`) ;
- vérification du certificat TLS activée par défaut ;
- suppression locale optionnelle pour obtenir une copie exacte ;
- configuration entièrement externalisée dans `config.env` ;
- images `linux/amd64` et `linux/arm64` publiées sur GHCR par GitHub Actions.

## 1. Prérequis

- Docker avec le plugin Docker Compose v2 ;
- les identifiants d’un compte FTP/FTPS ayant accès en lecture au dossier distant ;
- suffisamment d’espace libre dans le dossier de destination.

Vérifiez l’installation avec :

```sh
docker version
docker compose version
```

> **Sécurité :** le protocole `ftp` transmet les identifiants et les fichiers sans chiffrement. Utilisez `ftps` si votre serveur le propose. Le FTPS explicite est pris en charge, généralement sur le port 21 ; le FTPS implicite sur le port 990 ne l’est pas.

## 2. Configuration

Copiez le fichier d’exemple :

```sh
cp config.env.example config.env
chmod 600 config.env
```

Modifiez ensuite `config.env` :

```dotenv
LFTP_PROTOCOL=ftps
LFTP_HOST=ftp.exemple.fr
LFTP_PORT=21
LFTP_USER=utilisateur
LFTP_PASSWORD=mot_de_passe
REMOTE_DIR=/dossier/distant
LOCAL_DIR=/data

CRON_SCHEDULE=0 * * * *
TZ=Europe/Paris

MIRROR_DELETE=false
MIRROR_PARALLEL=2
LFTP_SSL_VERIFY=true
```

Le fichier `config.env` contient un secret : il est ignoré par Git et ne doit jamais être commité ni copié dans l’image.

### Paramètres

| Variable | Obligatoire | Valeur par défaut | Description |
|---|---:|---:|---|
| `LFTP_PROTOCOL` | Non | `ftp` | `ftp` pour du FTP classique ou `ftps` pour du FTPS explicite avec chiffrement du contrôle et des données. |
| `LFTP_HOST` | **Oui** | — | Nom DNS ou adresse IP du serveur, sans `ftp://`, sans port et sans chemin. |
| `LFTP_PORT` | Non | `21` | Port TCP du serveur, entre 1 et 65535. |
| `LFTP_USER` | **Oui** | — | Nom d’utilisateur du compte FTP/FTPS. |
| `LFTP_PASSWORD` | **Oui** | — | Mot de passe du compte. Il est transmis à LFTP par l’environnement et n’est pas écrit dans ses scripts temporaires. |
| `REMOTE_DIR` | **Oui** | — | Dossier distant à copier. Un chemin absolu comme `/exports/photos` ou relatif au répertoire initial du compte comme `photos` est accepté. |
| `LOCAL_DIR` | Non | `/data` | Dossier de destination **dans le conteneur**. Il est conseillé de conserver `/data` et de modifier le chemin hôte dans `compose.yml`. |
| `CRON_SCHEDULE` | Non | `0 * * * *` | Expression cron à cinq champs définissant les horaires de synchronisation. |
| `TZ` | Non | `Europe/Paris` | Fuseau horaire IANA utilisé pour la planification, par exemple `UTC`, `Europe/Bruxelles` ou `America/Montreal`. |
| `MIRROR_DELETE` | Non | `false` | Avec `true`, supprime dans `LOCAL_DIR` les fichiers et dossiers absents du serveur. Voir l’avertissement ci-dessous. |
| `MIRROR_PARALLEL` | Non | `2` | Nombre de fichiers téléchargés simultanément, avec un minimum de 1. |
| `LFTP_SSL_VERIFY` | Non | `true` | Vérifie le certificat du serveur en FTPS. La valeur `false` est déconseillée car elle facilite les attaques de type homme du milieu. |

Le contenu de `REMOTE_DIR` est copié directement dans `LOCAL_DIR`. Par exemple, le fichier distant `/dossier/distant/photo.jpg` devient `./data/photo.jpg` avec la configuration fournie.

> **Attention à `MIRROR_DELETE=true` :** cette option peut définitivement supprimer des fichiers locaux. Commencez avec `false`, vérifiez la destination et les journaux, puis activez la suppression uniquement si vous souhaitez un miroir strict. Elle est refusée lorsque `LOCAL_DIR=/`.

## 3. Planification

La valeur par défaut :

```dotenv
CRON_SCHEDULE=0 * * * *
TZ=Europe/Paris
```

lance la copie **toutes les heures à la minute 0** : 09:00, 10:00, 11:00, etc. Si le conteneur démarre à 09:35, la première exécution a lieu à 10:00. Il n’y a volontairement **pas de synchronisation immédiate au démarrage**.

Les cinq champs sont :

```text
┌──────────── minute (0–59)
│ ┌────────── heure (0–23)
│ │ ┌──────── jour du mois (1–31)
│ │ │ ┌────── mois (1–12)
│ │ │ │ ┌──── jour de la semaine (0–7, 0 et 7 = dimanche)
│ │ │ │ │
* * * * *
```

Exemples :

| Expression | Horaire |
|---|---|
| `*/15 * * * *` | Toutes les 15 minutes |
| `0 * * * *` | Toutes les heures à la minute 0 |
| `0 */6 * * *` | Toutes les 6 heures à la minute 0 |
| `30 2 * * *` | Tous les jours à 02:30 |
| `0 3 * * 0` | Tous les dimanches à 03:00 |

L’expression est validée au démarrage. Une expression invalide arrête le conteneur avec un message d’erreur.

Supercronic attend la fin d’une synchronisation avant d’en lancer une nouvelle à la même tâche. Un verrou supplémentaire empêche également les chevauchements avec une exécution manuelle.

## 4. Utilisation avec Docker Compose

### Adapter l’image

Dans `compose.yml`, remplacez :

```yaml
image: ghcr.io/votre-utilisateur/lftp-sync:latest
```

par l’adresse correspondant à votre dépôt, en minuscules :

```yaml
image: ghcr.io/mon-compte/lftp-sync:latest
```

Après avoir enregistré `config.env` et `compose.yml` :

```sh
mkdir -p data
docker compose pull
docker compose up -d
```

Consultez les journaux :

```sh
docker compose logs -f
```

Arrêtez le service :

```sh
docker compose down
```

Les fichiers restent dans `./data` après l’arrêt ou la suppression du conteneur.

### Explication de `compose.yml`

```yaml
services:
  lftp-sync:
    image: ghcr.io/votre-utilisateur/lftp-sync:latest
    env_file:
      - ./config.env
    volumes:
      - ./data:/data
    restart: unless-stopped
    init: true
    security_opt:
      - no-new-privileges:true
```

- **`services`** : contient les services gérés par Compose. Ici, un seul service est nécessaire.
- **`lftp-sync`** : nom du service, utilisé notamment dans les journaux et les commandes Compose.
- **`image`** : image téléchargée depuis GitHub Container Registry. Le tag `latest` suit la branche `main` ; un tag de version comme `1.0.0` permet de figer la version.
- **`env_file`** : injecte les variables de `config.env` dans le conteneur, sans les intégrer à l’image.
- **`volumes`** : monte le dossier hôte `./data` à l’emplacement `/data` du conteneur. C’est ce montage qui conserve les téléchargements sur votre ordinateur.
- **`restart: unless-stopped`** : redémarre automatiquement le service après une erreur ou un redémarrage de Docker, sauf si vous l’avez arrêté explicitement.
- **`init: true`** : ajoute le petit processus `init` de Docker pour gérer correctement les signaux et les processus enfants.
- **`no-new-privileges:true`** : empêche les processus du conteneur d’obtenir des privilèges supplémentaires.

Pour choisir une autre destination sur l’ordinateur, modifiez uniquement la partie gauche du volume :

```yaml
volumes:
  - /mnt/sauvegardes/mon-serveur:/data
```

Conservez alors `LOCAL_DIR=/data` dans `config.env`.

### Lancer une copie immédiatement

Sans modifier la planification :

```sh
docker compose exec lftp-sync /app/entrypoint.sh --sync-now
```

Cette commande nécessite un conteneur déjà démarré. Les journaux de la copie apparaissent dans la sortie de la commande.

### Mettre à jour

```sh
docker compose pull
docker compose up -d
```

## 5. Publication de l’image sur GHCR

Le workflow `.github/workflows/docker.yml` est déjà configuré.

### Première publication

1. Créez un dépôt GitHub et envoyez-y le code sur la branche `main`.
2. Ouvrez l’onglet **Actions** : les tests sont exécutés avant la construction de l’image.
3. Après leur réussite, les images `amd64` et `arm64` sont publiées sur `ghcr.io` avec le `GITHUB_TOKEN` fourni automatiquement par GitHub.
4. Dans la page du package GHCR associé au dépôt, vérifiez sa visibilité. Rendez-le public si vous voulez permettre `docker compose pull` sans authentification.
5. Mettez l’adresse exacte de l’image dans `compose.yml`.

Aucun secret Docker Hub ou token personnel n’est nécessaire. Le workflow accorde uniquement les permissions `contents: read` et `packages: write`.

### Déclenchement et tags

- un push sur `main` publie les tags `main` et `latest` ;
- un tag Git comme `v1.2.3` publie `1.2.3` et `1.2` ;
- le workflow peut aussi être lancé manuellement avec **Run workflow**.

Exemple pour publier une version :

```sh
git tag v1.0.0
git push origin v1.0.0
```

Pour figer cette version dans Compose :

```yaml
image: ghcr.io/mon-compte/lftp-sync:1.0.0
```

Si le package GHCR reste privé, il faut d’abord s’authentifier avec un token GitHub ayant la permission `read:packages` :

```sh
docker login ghcr.io
```

## 6. Construction locale sans GHCR

Depuis la racine du projet :

```sh
docker build -t lftp-sync:local .
```

Remplacez ensuite temporairement l’image dans `compose.yml` :

```yaml
image: lftp-sync:local
```

Puis démarrez sans exécuter `docker compose pull` :

```sh
docker compose up -d
```

## 7. Tests

Les tests utilisent des doubles de LFTP et Supercronic ; ils ne contactent aucun serveur :

```sh
sh tests/test.sh
```

Ils vérifient notamment la génération des commandes LFTP, l’absence du mot de passe dans le script temporaire, les options FTPS, la suppression optionnelle, la planification et la validation des paramètres.

## 8. Dépannage

### Le conteneur redémarre en indiquant qu’une variable est obligatoire

Vérifiez que `config.env` se trouve au même niveau que `compose.yml` et que `LFTP_HOST`, `LFTP_USER`, `LFTP_PASSWORD` et `REMOTE_DIR` sont renseignés.

### Échec d’authentification

Contrôlez l’utilisateur, le mot de passe, le protocole et le port. Testez également que le compte a le droit de lire le dossier distant. Les mots de passe ne sont pas affichés dans les journaux du projet.

### Erreur de certificat en FTPS

Installez sur le serveur un certificat valide pour le nom indiqué dans `LFTP_HOST`. `LFTP_SSL_VERIFY=false` permet un contournement temporaire, notamment avec un certificat auto-signé, mais désactive une protection importante.

### Aucune exécution à l’heure attendue

Vérifiez `CRON_SCHEDULE`, `TZ` et l’heure du conteneur. La planification par défaut attend la prochaine heure pleine et ne lance rien au démarrage. Utilisez `--sync-now` pour tester immédiatement la connexion.

### La copie semble bloquée après une erreur réseau

LFTP effectue au maximum deux nouvelles tentatives avec un délai réseau de 30 secondes. Supercronic journalise le code de retour et reprendra à la prochaine échéance.

### Problèmes de connexion aux données FTP

Le mode passif est activé. Le serveur et les équipements réseau intermédiaires doivent autoriser les connexions sortantes du conteneur vers les ports de données passifs annoncés par le serveur. Aucun port entrant n’est exposé par `compose.yml`.

### Les fichiers téléchargés appartiennent à root

Le conteneur s’exécute avec son utilisateur par défaut. Selon la configuration Docker de l’hôte, les fichiers du volume peuvent donc appartenir à `root`. Ajustez les permissions du dossier hôte si nécessaire.
