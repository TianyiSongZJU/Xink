using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using Xink;

class Integration {
    static void Check(bool value,string name) { if(!value) throw new Exception(name); Console.WriteLine("PASS "+name); }
    static int Main() {
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        string own=Program.DeviceId();
        Check(own==Program.DeviceId(),"device UUID is persistent");
        var directory=new Uri(Program.Endpoint);
        var created=new List<string>();
        using(var client=Program.CreateClient()) {
            try {
                var offline=new DeviceRecord {device_id=Guid.NewGuid().ToString("D"),hostname="Xink-offline-integration",platform="macos",ip="192.0.2.1",timestamp=1};
                created.Add(offline.device_id);
                Program.UploadTo(client,directory,offline).GetAwaiter().GetResult();
                string text;
                Check(Program.Agent("devices",out text),"native Oink devices query");
                var native=Program.ParseOinkMembers(text);
                var mac=native.FirstOrDefault(m=>!(bool)m["is_self"] && ((Dictionary<string,object>)m["device"])["os"] as string=="macos" && m["link"]!=null);
                string macId=null;
                if(mac!=null) {
                    var device=(Dictionary<string,object>)mac["device"];
                    string address=(string)((Dictionary<string,object>)mac["link"])["remote_address"];
                    string ip=address.Substring(0,address.LastIndexOf(':'));
                    var record=new DeviceRecord {device_id=Guid.NewGuid().ToString("D"),hostname=(string)device["name"],platform="macos",ip=ip,timestamp=1};
                    macId=record.device_id; created.Add(macId);
                    Program.UploadTo(client,directory,record).GetAwaiter().GetResult();
                }
                var peers=Program.ReadPeers(own).GetAwaiter().GetResult();
                Check(peers.All(p=>p.device_id!=own),"real PROPFIND excludes self");
                Check(peers.Any(p=>p.device_id==offline.device_id && p.timestamp==1),"real old offline record is retained");
                if(macId!=null) Check(peers.Any(p=>p.device_id==macId),"real macos protocol record is readable");
                string exe=Path.Combine(Program.Home,"Xink.exe");
                using(var p=Process.Start(new ProcessStartInfo(exe) {UseShellExecute=false,CreateNoWindow=true})) {
                    Check(p.WaitForExit(45000) && p.ExitCode==0,"installed Xink publishes, reads, attempts peers and auto exits");
                }
                var result=new System.Web.Script.Serialization.JavaScriptSerializer().Deserialize<RunResult>(File.ReadAllText(Path.Combine(Program.Home,"last-run.json")));
                Check(result.device_id==own && result.upload=="ok" && result.discovery=="ok" && result.peers>=created.Count,"installed run uses shared protocol and stable UUID");
                Check(result.error==null,"offline record produces no error dialog");
                if(macId!=null) Check(result.connected>0 && result.connection=="connected","native paired Mac connection is confirmed");
                using(var response=client.GetAsync(new Uri(directory,own+".json")).GetAwaiter().GetResult()) {
                    Check(response.IsSuccessStatusCode,"own UUID record exists in real WebDAV");
                    var bytes=response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();
                    Check(bytes[0]==123 && Program.ParseRecord(Program.Utf8.GetString(bytes),own,"")!=null,"real five-field JSON is UTF-8 without BOM");
                }
            } finally {
                foreach(string id in created) {
                    using(var response=client.DeleteAsync(new Uri(directory,id+".json")).GetAwaiter().GetResult())
                        Check(response.IsSuccessStatusCode || response.StatusCode==HttpStatusCode.NotFound,"removed only temporary integration UUID "+id);
                }
            }
        }
        return 0;
    }
}
