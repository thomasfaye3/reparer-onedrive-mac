# Réparer OneDrive (macOS)

Une petite application Mac qui vérifie que OneDrive et les bibliothèques SharePoint se synchronisent vraiment, et qui répare ce qui bloque, sans tout désinstaller à chaque fois.

![Accueil](docs/captures/1-accueil.png)

> Les captures de cette page viennent du mode démonstration : tous les noms sont inventés.

## Télécharger

**[Télécharger Réparer OneDrive (zip)](https://github.com/thomasfaye3/reparer-onedrive-mac/releases/latest/download/Reparer-OneDrive.zip)**

1. Ouvrir le zip, glisser « Réparer OneDrive » dans Applications.
2. Au premier lancement, macOS refuse l'application parce qu'elle vient d'Internet et n'est pas passée par l'App Store. Aller dans Réglages Système › Confidentialité et sécurité, puis cliquer « Ouvrir quand même ».

Fonctionne sur Mac Intel et Apple Silicon, à partir de macOS 13.

## Pourquoi cette application

Sur Mac, OneDrive casse régulièrement les dossiers partagés (SharePoint), et les pannes se ressemblent d'un poste à l'autre :

- une bibliothèque partagée cesse de se synchroniser, parfois sans aucun message ;
- des fichiers créés sur le Mac ne partent jamais en ligne ;
- un dossier ne répond plus, et tout ce qui le lit reste bloqué ;
- après une mise à jour de OneDrive, **tous les alias du Bureau et les favoris du Finder sont cassés d'un coup**.

Ce dernier point vient d'un changement de fond. À l'automne 2026, OneDrive pour Mac a changé de moteur de synchronisation (« Native Sync Engine », à partir de la version 26.189), et avec lui la façon de ranger les bibliothèques partagées :

| | Ancien rangement (jusqu'à la 26.173) | Nouveau rangement (26.189 et après) |
|---|---|---|
| Sur le disque | un seul dossier « Bibliothèques partagées » qui contient tout | un dossier par bibliothèque |
| Adresse réelle | `CloudStorage/OneDrive-Bibliothèquespartagées-<org>/<bibliothèque>/…` | `CloudStorage/OneDrive-<org>–<bibliothèque>/…` |

Un alias du Finder retient l'adresse réelle. Quand elle change, il ne mène plus nulle part.

La réponse habituelle, « on désinstalle tout et on recommence », prend une heure par poste et ne règle pas les alias. Cette application fait le diagnostic en une minute, répare ce qui peut l'être en un clic, et garde la remise à zéro comme dernier recours, avec une sauvegarde avant.

## Ce qu'elle fait

### 1. Un bilan complet

OneDrive est-il lancé et connecté ? Quelle version, quel rangement, les mises à jour sont-elles bloquées ? Chaque bibliothèque répond-elle, en ligne et sur le Mac ? Reste-t-il des opérations en attente ou en erreur ? Des noms de fichiers refusés ? Des raccourcis cassés ?

S'il existe d'anciens dossiers OneDrive mis de côté par macOS (leur nom finit par une date), le bilan les compare avec OneDrive et donne la liste des fichiers peut-être restés dedans. Il ne copie et ne supprime rien.

Ce que l'application n'a pas pu lire est affiché « inconnu » ou « pas contrôlé », jamais « OK ».

![Bilan](docs/captures/2-bilan.png)

Le bouton « Réparer » fait ce qui est sans risque : relancer OneDrive, retirer les restes d'anciennes synchronisations, et **remettre une bibliothèque partagée sans passer par le site SharePoint**.

### 2. Les raccourcis qui ne cassent plus

L'application retrouve les alias, les liens et les favoris de la barre latérale du Finder qui visent OneDrive, et les classe :

- **cassé** : il ne mène plus nulle part ;
- **fragile** : il marche, mais cassera au prochain changement ;
- **vers une archive** : il ouvre un ancien dossier que OneDrive ne synchronise plus. C'est le plus trompeur : tout a l'air normal, mais le travail enregistré là ne part jamais en ligne.

Elle les refait en passant par les liens que **OneDrive recrée lui-même** dans le dossier personnel (`~/OneDrive - <org>`, `~/<org>/<bibliothèque>`). Ces liens gardent le même nom dans les deux rangements : un raccourci qui passe par eux suit OneDrive tout seul.

L'application cherche elle-même la bonne destination, avec une règle fixe : **toujours la synchronisation en cours la plus récente, jamais un vieux dossier.** Si elle est sûre, le raccourci est coché d'avance. Si elle l'a seulement retrouvé par son nom, il est marqué « à vérifier » et reste décoché. Si elle ne trouve rien, elle dit pourquoi, et « Choisir… » permet de montrer le dossier. « Tout sélectionner » coche tout ce qui a une nouvelle destination, y compris les « à vérifier » : les relire avant. Un raccourci que macOS n'a pas pu lire n'est jamais coché d'un bloc.

![Raccourcis](docs/captures/3-raccourcis.png)

Rien ne bouge sans un clic. Rien n'est supprimé : l'ancien raccourci est mis de côté, et l'opération s'annule depuis l'historique. Si la réparation échoue, le raccourci d'origine est remis en place.

### 3. Les noms refusés

OneDrive refuse certains noms (caractères interdits, noms réservés, chemins trop longs) et laisse ces fichiers de côté sans prévenir. L'application les liste, propose un nouveau nom, et sait les renommer ou les sortir de OneDrive. Tout est annulable.

![Noms refusés](docs/captures/4-noms-refuses.png)

### 4. La remise à zéro, en dernier recours

Quand rien d'autre ne marche :

1. **Sauvegarde** des fichiers présents sur le Mac, copie vérifiée fichier par fichier. Sur le Mac s'il y a la place, sinon sur un disque externe ou un lecteur réseau. Si une seule copie échoue, ou si un dossier ne peut pas être lu, rien n'est effacé. Les anciens dossiers mis de côté par macOS restent à leur place.
2. **Nettoyage complet** de la configuration de OneDrive, y compris les restes que l'outil de Microsoft laisse et qui font dire à une version plus ancienne « mise à jour obligatoire ».
3. **Choix de la version** à remettre : garder celle en place, revenir à la dernière version sans le nouveau moteur (mises à jour bloquées, et le blocage est contrôlé), ou installer la dernière.
4. Après la reconnexion du compte, le bilan remet les bibliothèques, compare OneDrive avec la sauvegarde, et propose de refaire les raccourcis.

![Remise à zéro](docs/captures/5-remise-a-zero.png)

## Les garde-fous

- **Rien en dur.** Aucun nom d'organisation ni chemin n'est écrit dans le code : tout est lu sur le disque. L'application marche pour n'importe quel compte professionnel, avec zéro, une ou plusieurs bibliothèques.
- **Jamais de « tout va bien » par défaut.** Un dossier OneDrive cassé peut bloquer une lecture pendant des minutes. Chaque lecture a un délai, et une lecture sans réponse donne « état inconnu », jamais « OK ».
- **Aucun téléchargement forcé.** Les fichiers « en ligne uniquement » ne sont jamais ouverts.
- **Une destination est contrôlée avant d'être proposée.** macOS pose une étiquette sur les dossiers que OneDrive synchronise vraiment : sans elle, l'application n'y envoie aucun raccourci. Elle recontrôle après la réparation.
- **Annulable et noté dans un journal.** Renommages, mises à l'écart, raccourcis refaits. La remise à zéro, elle, ne s'annule pas : c'est pour cela qu'elle commence par une sauvegarde.
- **Droits administrateur** : seulement pour installer OneDrive, par la fenêtre de mot de passe de macOS. L'installateur doit porter la signature de Microsoft, vérifiée deux fois, la seconde juste avant l'installation.
- **Confirmation** avant toute action qui efface ou remplace.

## Essayer sans risque

Le mode démonstration montre tous les écrans avec de faux exemples. Aucun bouton n'agit.

```
open -a "Réparer OneDrive" --args --demo
```

D'autres modes, en ligne de commande, ne changent rien non plus :

| Option | Ce qu'elle fait |
|---|---|
| `--selftest` | essais automatiques de la logique |
| `--verifier` | le bilan réel, dans le terminal |
| `--raccourcis` | la liste des raccourcis vers OneDrive |
| `--simuler-remise` | tout ce que ferait la remise à zéro, sans rien toucher |

## Fabriquer l'application

Il faut un Mac avec Xcode. L'application est universelle (Intel et Apple Silicon) et tourne à partir de macOS 13.

```
cd projet/ReparerOneDrive
scripts/build-app.sh
```

Le script compile, lance les essais automatiques, assemble l'application et la pose dans Applications.

## L'ancienne version de OneDrive

L'installateur de la dernière version sans le nouveau moteur (26.173.0906.0008, 400 Mo) n'est pas dans l'application. Il est gardé dans la [réserve du projet](https://github.com/thomasfaye3/reparer-onedrive-mac/releases/tag/installateurs), au cas où Microsoft le retirerait de son site.

Quand on choisit de revenir à cette version, l'application le télécharge dans la réserve, et chez Microsoft si la réserve ne répond pas. C'est le fichier d'origine de Microsoft, non modifié : l'application contrôle sa signature Microsoft et son empreinte avant de l'installer, et refuse tout autre fichier.

Sans Internet : poser le fichier `OneDrive-26.173.0906.0008.pkg` dans le même dossier que l'application, elle le prendra là.

## Corrections de décembre 2026

**Raccourcis**
- Un raccourci pouvait être refait vers un ancien dossier mis de côté. Ce n'est plus possible, et les raccourcis déjà mal refaits sont repérés et corrigés.
- La nouvelle destination est cherchée automatiquement. Plus de case grisée, et un bouton « Tout sélectionner ».
- Si un vrai fichier a pris la place d'un raccourci depuis la recherche, l'application n'y touche pas.

**Sauvegarde et remise à zéro**
- Une bibliothèque avec une parenthèse dans son nom pouvait être oubliée par la sauvegarde. Corrigé.
- La sauvegarde est remesurée une fois OneDrive fermé, et refusée si un dossier est illisible.
- Le résultat du nettoyage et de l'installation est contrôlé, et l'application dit si OneDrive n'est plus installé.

**Bilan et suivi**
- Un contrôle qui n'a rien pu lire n'affiche plus « OK ».
- « Tout est synchronisé » ne s'affiche plus quand une bibliothèque est introuvable.

**Fenêtre**
- La croix quitte vraiment l'application. Une réparation en cours se termine d'abord.

## Limites connues

- **Pas encore essayé sur un vrai poste :** la remise à zéro complète, et la réparation des raccourcis depuis les corrections ci-dessus. Pour une première fois, choisir un Mac où l'on a le temps.
- Si la même bibliothèque est synchronisée à deux endroits, seul le plus récent est suivi.
- Un raccourci vers un ancien dossier numéroté du dossier personnel (« … 2 », « … 3 ») n'est pas signalé.
- Il est arrivé qu'un « 2 » s'ajoute au nom de raccourcis juste après leur réparation. La cause n'est pas connue.
- La connexion du compte Microsoft reste manuelle.
- Un favori du Finder déjà mort n'est retrouvé que par son nom, et seulement s'il est au premier niveau d'une bibliothèque.
- Un dossier renommé ou déplacé sur SharePoint casse quand même son raccourci.
- Les favoris du Finder passent par une ancienne porte d'Apple, qui marche sous macOS 26 et 27 mais peut disparaître.
- Outil indépendant, sans lien avec Microsoft. OneDrive et SharePoint sont des marques de Microsoft.
