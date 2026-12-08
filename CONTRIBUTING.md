# Contributing to OneMac

Thanks for helping improve OneMac. Issues and pull requests are welcome.

## Before you start

- Search existing issues and pull requests to avoid duplicating work.
- For a large change, open an issue first to agree on the approach.
- Keep changes focused and include tests for behavior you add or fix.
- Never include credentials, tokens, private keys, local machine paths, or personal data in a change.
- `main` is protected: all changes must come through a pull request; direct pushes, force-pushes, and branch deletion are disabled.

## Development workflow

1. Fork the repository and clone your fork.
2. Create a branch for your change:

   ```bash
   git switch -c feature/short-description
   ```

3. Make the change and run the relevant checks:

   ```bash
   cd macOS
   swift test
   swift run MacRemoteSelfTest
   ```

   For Android changes:

   ```bash
   cd android
   ./gradlew testDebugUnitTest
   ./gradlew assembleDebug
   ```

4. Commit focused changes with a descriptive message.
5. Push your branch to your fork and open a pull request against `khalil2357/Onemac` on `main`.
6. Describe the problem and solution, list the checks you ran, and include screenshots for visible UI changes.

## Review expectations

Be respectful and constructive. Reviewers may request changes, tests, or clarification before merging. Changes that delete files, modify system services, handle credentials, or perform database writes should explain their safety behavior and be tested carefully.

## License

No license has been selected for this repository yet. Do not assume that public visibility grants permission to reuse or redistribute its code. The repository owner should add a license before accepting contributions as an open-source project.
