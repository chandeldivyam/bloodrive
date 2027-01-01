// Shows a page, from a file or an address, in an Electron window that can't take the keyboard. Prints its pid once
// the page is there, and quits after two minutes.
const { app, BrowserWindow } = require('electron')
app.setActivationPolicy('accessory')
app.whenReady().then(() => {
  const w = new BrowserWindow({ x: 80, y: 60, width: 640, height: 560, show: false, focusable: false })
  const page = process.argv[process.argv.length - 1]
  if (page.startsWith('http')) w.loadURL(page)
  else w.loadFile(page)
  w.webContents.on('did-finish-load', () => { w.showInactive(); console.log(process.pid) })
  setTimeout(() => app.exit(0), 120000)
})
