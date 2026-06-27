# Capstone Intelligent Car Assistant

Flutter-based dashboard for our SYSC 4907 capstone project. Today it showcases
the UI flow for an intelligent vehicle companion; next milestones will wire in
live OBD-II data, AI assistance, maintenance scheduling, and cloud sync.

## Screens in the current prototype

- `Dashboard`: placeholder telemetry cards for fuel, oil life, tire pressure, and battery health.
- `OBD2`: entry point for upcoming diagnostics and trouble codes.
- `AI Chat`: conversational assistant mock.
- `Maintenance`: space for service history and reminders.
- `Profile`: space for driver profile and settings.

## Getting started

1. Install Flutter (3.9.2+) and platform toolchains (`flutter doctor` should pass).
2. Clone the repo and fetch dependencies:
   ```bash
   git clone https://github.com/AmrAbdel-Rahman/Capstone-Intelligent-Car-Assistant.git
   cd Capstone-Intelligent-Car-Assistant
   flutter pub get
   ```
3. Run on Windows (desktop) – other targets will be enabled later:
   ```bash
   flutter run -d windows
   ```

## Contributing workflow

- Create a branch per task (`feature/obd-reader`, `fix/theme-contrast`, etc.).
- Keep `main` protected; open pull requests for review before merging.
- Link GitHub Issues / Projects cards to track progress.
- Run `flutter analyze` and `flutter test` (once we add tests) before opening a PR.

## Roadmap highlights

- Integrate Bluetooth OBD-II reader and real-time telemetry.
- Persist data in a shared backend (Supabase/Firebase/Azure TBD).
- Add authentication and user profiles.
- Build automated CI (GitHub Actions) for linting, tests, and build checks.
