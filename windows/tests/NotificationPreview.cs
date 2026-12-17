using System;
using System.Windows.Forms;
using System.Collections.Generic;
using Xink;
class NotificationPreview {
    [STAThread] static void Main(string[] args) {
        Application.EnableVisualStyles();
        string state=args.Length>0?args[0]:"connected";
        var result=new RunResult {ip="10.192.2.10",launch=state=="fallback"?"fallback-ui":"already-running",discovery="ok",connected=state=="connected"?1:0,
            devices=new List<DeviceRecord> {new DeviceRecord {hostname="Example Mac",ip="192.0.2.20",platform="macos",timestamp=Program.UnixNow()}}};
        if(state=="empty")result.devices.Clear();
        using(var card=new NotificationCard(result,args.Length>1?Int32.Parse(args[1]):3000,true)) Application.Run(card);
    }
}
