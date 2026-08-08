# Security

HomebrewGM exposes administrative actions and should be installed only on a
server whose operators understand AzerothCore RBAC.

Please report vulnerabilities privately through GitHub's **Report a
vulnerability** feature instead of opening a public issue. Include the addon
version, server-module version, AzerothCore and mod-playerbots commits, and a
minimal reproduction when possible.

The module does not create permissions. Every structured action is restricted
to authenticated GM accounts and checked against its corresponding AzerothCore
RBAC permission and target security level.
