# Flutter structure

FitNEP uses feature-first Model–View–ViewModel (MVVM). Open `features/<feature>/`
and use the layer that owns the change.

| Layer | Folder | Owns |
| --- | --- | --- |
| Model | `model/` | Entities, validation, repositories, data sources, and API services |
| View | `view/pages/`, `view/widgets/` | Screens, components, and UI interactions |
| ViewModel | `view_model/` | Riverpod controllers and providers that expose and coordinate feature state |

`app/` wires startup, routes, access gates, and the theme. `shared/` provides
cross-feature widgets, assets, Firebase setup, and the HTTP client. Feature tests
mirror the layers under `test/features/`. App-wide widget flows are in
`test/widgets/`.

The backend lives in the top-level `functions/` directory. Firebase rules and
indexes are in `firestore.rules` and `firestore.indexes.json` at the repository root.
