# Conventions de présentation

La référence retenue est la disposition des unités de mORMot2 fournies, notamment `mormot.core.threads.pas`, avec une adaptation aux identifiants déjà publics dans LazDesk Next.

- Pascal : indentation de deux espaces, aucun onglet ; `begin`, `end`, `try`, `finally` et `except` sur leurs propres lignes. Une instruction par ligne.
- `uses` aéré, un nom d’unité par ligne dans les listes longues ; `var`, `type`, `const` et les visibilités des classes séparés de leurs déclarations.
- Espaces autour des opérateurs, après les virgules ; parenthèses d’appel accolées au nom. Les conditions et signatures longues sont réparties sur plusieurs lignes.
- Séparer les méthodes par une ligne vide, ainsi que les blocs fonctionnels utiles. Privilégier les commentaires expliquant un contrat, un choix ou une contrainte plutôt qu’une répétition du code.
- Les noms d’unités, de types, de champs, de méthodes et les directives existants sont conservés : pas de renommage massif de l’API publique. La casse des identifiants historiques est donc maintenue.
- Bridges natifs : style Allman, deux espaces, largeur cible de 100 colonnes, configuration `.clang-format` fournie. Les scripts Python utilisent une présentation Python conventionnelle (quatre espaces).

Le formatage ne doit pas être mêlé aux modifications métier lors des prochaines évolutions. La comparaison lexicale effectuée sur 0.2.1 ne remplace pas la compilation, les tests fonctionnels ou une revue.
