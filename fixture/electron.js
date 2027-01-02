// Shows a page, from a file or an address, in an Electron window that can't take the
// keyboard. Prints its pid once the page is there, and quits after two minutes.
// With "typing" before the page, it can take the keyboard, but only on a virtual Mac.
const { app, BrowserWindow } = require('electron')
const typing = process.argv.includes('typing')
if (typing && require('child_process').execFileSync('/usr/sbin/sysctl', ['-n', 'kern.hv_vmm_present']).toString().trim() !== '1') {
  console.error("this takes the keyboard, so it only runs on a virtual Mac")
  process.exit(1)
}
if (!typing) app.setActivationPolicy('accessory')
app.whenReady().then(() => {
  const w = new BrowserWindow({ x: 80, y: 60, width: 640, height: 560, show: false, focusable: typing })
  const page = process.argv[process.argv.length - 1]
  if (page.startsWith('http')) w.loadURL(page)
  else w.loadFile(page)
  w.webContents.on('did-finish-load', () => { w.showInactive(); console.log(process.pid) })
  setTimeout(() => app.exit(0), 120000)
})
