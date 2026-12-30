# xui-auto-installer

An interactive helper for installing and managing the official [3X-UI](https://github.com/MHSanaei/3x-ui) project on a fresh VPS.

> Early development. Review the scripts before running them. Test on a disposable VPS or snapshot first; do not experiment on a production server.

## Requirements

- Debian 12/13 or Ubuntu 22.04/24.04
- Root access
- Internet connection

## Install

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/askerov911-coder/xui-auto-installer/main/install.sh)
```

The installer downloads and runs the upstream 3X-UI installer only after showing its source and asking for confirmation. This project does not modify the upstream installer.

## Menu

- Install or update official 3X-UI
- Show service status
- Restart 3X-UI
- View recent logs
- Open the official 3X-UI management menu

## Security

The upstream installer is maintained by MHSanaei. Review its source and this repository before execution. Never run an installer you do not trust with root privileges.

## License

MIT. The upstream 3X-UI project retains its own license and terms.
