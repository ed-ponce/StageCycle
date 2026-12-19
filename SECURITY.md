# Security

StageCycle is a local macOS utility and has no network service or account system. It requests Accessibility permission to inspect Stage Manager and other applications' window metadata, and may register itself as a user login item.

The project is experimental and has not undergone a security audit.

## Reporting a concern

Do not post security-sensitive details or personal diagnostic logs in a public issue. Use GitHub's private vulnerability reporting for this repository if it is enabled; otherwise contact the repository owner privately through the contact details on their GitHub profile.

## Diagnostic data

StageCycle does not intentionally record window titles or document names. Exported reports include the OS version, architecture, app version, permission/login-item status and diagnostic log. The export replaces the current user's home-directory path with `~`; review the report before sharing it.
