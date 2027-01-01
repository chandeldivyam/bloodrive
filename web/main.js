const {app,BrowserWindow}=require('electron'); app.whenReady().then(()=>{const w=new BrowserWindow({width:900,height:650}); w.loadFile(__dirname+'/page.html')});
