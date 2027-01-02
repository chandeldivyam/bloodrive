// The page in Electron, in a window that can take the keyboard. Only on a virtual Mac.
const { app, BrowserWindow } = require('electron')
if (!require('child_process').execSync('sysctl -n hw.model').toString().startsWith('VirtualMac')) process.exit(3)
app.whenReady().then(() => {
  const w = new BrowserWindow({ x: 80, y: 60, width: 640, height: 500 })
  w.loadURL(process.argv[process.argv.length - 1])
  w.webContents.on('did-finish-load', () => { w.show(); app.focus({ steal: true }); console.log(process.pid) })
  setTimeout(() => app.exit(0), 300000)
})
