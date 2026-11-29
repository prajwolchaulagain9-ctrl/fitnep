# Flutter structure

FitNEP organizes Flutter code by Model–View–ViewModel (MVVM) layer. Each layer
groups related files in feature subfolders such as `authentication/`,
`health_assessment/`, and `packages/`.

| Layer | Folder | Owns |
| --- | --- | --- |
| Model | `model/` | Entities, data models, and validation |
| View | `view/` | Screens, widgets, routes, themes, and assets |
| ViewModel | `viewmodel/` | Controllers, providers for UI state, and use cases |
| Repository | `repo/` | Repositories, services, data sources, and shared API and Firebase clients |

`main.dart` starts the Flutter app. `view/app.dart` wires startup and routing.
Cross-feature widgets are in `view/shared/widgets/`. Feature tests are grouped
under `test/features/`, and app-wide flows are tested in `test/widgets/`.

The backend lives in the top-level `functions/` directory. Firebase rules and
indexes are in `firestore.rules` and `firestore.indexes.json` at the repository root.
