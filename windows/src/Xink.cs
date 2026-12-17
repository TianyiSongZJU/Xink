using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.NetworkInformation;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using System.Xml;
using Microsoft.Win32;

namespace Xink {
public sealed class Credential { public string User; public string Password; }
public sealed class DeviceRecord {
    public string device_id, hostname, platform, ip;
    public long timestamp;
}
public sealed class RunResult {
    public string device_id, ip, upload, launch, error, discovery, discovery_error, connection;
    public long timestamp;
    public int attempts, peers, connected;
    public List<DeviceRecord> devices=new List<DeviceRecord>();
}
public static class Program {
    public static readonly string Home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Xink");
    public const string Endpoint = "https://dav.jianguoyun.com/dav/xink/";
    public static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    public static long UnixNow() { return (long)(DateTime.UtcNow - new DateTime(1970,1,1)).TotalSeconds; }
    public static bool IsCampus(IPAddress ip) {
        byte[] b = ip.GetAddressBytes();
        return b.Length == 4 && b[0] == 10 && b[1] == 192;
    }
    public static bool ValidIPv4(string value) {
        if(String.IsNullOrEmpty(value)) return false;
        string[] parts=value.Split('.');
        if(parts.Length!=4) return false;
        foreach(string part in parts) {
            int number;
            if(part.Length<1 || part.Length>3 || (part.Length>1 && part[0]=='0') ||
                part.Any(c=>c<'0' || c>'9') || !Int32.TryParse(part,out number) || number>255) return false;
        }
        return true;
    }
    public static string DeviceId() {
        using(var key=Registry.CurrentUser.CreateSubKey(@"Software\Xink")) {
            string saved=key.GetValue("DeviceId") as string;
            Guid id;
            if(saved!=null) {
                if(!Guid.TryParseExact(saved,"D",out id)) throw new InvalidOperationException("Xink 设备 ID 损坏，请检查本机配置。");
                return id.ToString("D");
            }
            string value=Guid.NewGuid().ToString("D");
            key.SetValue("DeviceId",value,RegistryValueKind.String);
            return value;
        }
    }
    public static DeviceRecord LocalRecord(string ip) {
        if(!ValidIPv4(ip) || !IsCampus(IPAddress.Parse(ip))) throw new InvalidOperationException("拒绝发布非校园网 IPv4。");
        return new DeviceRecord { device_id=DeviceId(), hostname=Environment.MachineName, platform="windows", ip=ip, timestamp=UnixNow() };
    }
    public static string FindAddress() {
        var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var options = new EnumerationOptions { Timeout = TimeSpan.FromSeconds(5) };
        using (var search = new ManagementObjectSearcher(new ManagementScope(@"\\.\root\StandardCimv2"),
            new ObjectQuery("SELECT InterfaceGuid FROM MSFT_NetAdapter WHERE HardwareInterface=True AND Virtual=False AND InterfaceOperationalStatus=1 AND (NdisPhysicalMedium=9 OR NdisPhysicalMedium=1)"), options))
        using (var rows = search.Get()) {
            foreach (ManagementObject row in rows) using(row) { ids.Add(((string)row["InterfaceGuid"]).Trim('{','}')); }
        }
        var addresses = new SortedSet<string>(StringComparer.Ordinal);
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces()) {
            if (!ids.Contains(nic.Id.Trim('{','}')) || nic.OperationalStatus != OperationalStatus.Up || nic.NetworkInterfaceType != NetworkInterfaceType.Wireless80211) continue;
            foreach (var u in nic.GetIPProperties().UnicastAddresses)
                if (IsCampus(u.Address) && u.DuplicateAddressDetectionState == DuplicateAddressDetectionState.Preferred) addresses.Add(u.Address.ToString());
        }
        if (addresses.Count == 0) throw new InvalidOperationException("未找到物理 Wi-Fi 上有效的 10.192.0.0/16 IPv4 地址。");
        if (addresses.Count > 1) throw new InvalidOperationException("检测到多个校园网 Wi-Fi IPv4，无法确定当前地址。");
        return addresses.Single();
    }
    public static void SaveCredential(string user, string password) {
        if (String.IsNullOrWhiteSpace(user) || String.IsNullOrWhiteSpace(password)) throw new ArgumentException("凭据不能为空。");
        byte[] plain = Utf8.GetBytes(Json.Serialize(new Credential {User=user, Password=password}));
        try { Directory.CreateDirectory(Home); File.WriteAllBytes(Path.Combine(Home,"credentials.dpapi"), ProtectedData.Protect(plain,null,DataProtectionScope.CurrentUser)); }
        finally { Array.Clear(plain,0,plain.Length); }
    }
    public static Credential LoadCredential() {
        byte[] plain = ProtectedData.Unprotect(File.ReadAllBytes(Path.Combine(Home,"credentials.dpapi")),null,DataProtectionScope.CurrentUser);
        try { return Json.Deserialize<Credential>(Utf8.GetString(plain)); } finally { Array.Clear(plain,0,plain.Length); }
    }
    public static HttpClient CreateClient() {
        var c = LoadCredential();
        var handler = new HttpClientHandler { AllowAutoRedirect=false, UseCookies=false };
        var client = new HttpClient(handler) { Timeout=TimeSpan.FromSeconds(10) };
        byte[] auth = Utf8.GetBytes(c.User+":"+c.Password);
        try { client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Basic",Convert.ToBase64String(auth)); }
        finally { Array.Clear(auth,0,auth.Length); c.Password=null; c.User=null; }
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Xink/2.0");
        return client;
    }
    public static async Task UploadOnce(DeviceRecord record) {
        using (var client = CreateClient()) {
            await UploadTo(client,new Uri(Endpoint),record).ConfigureAwait(false);
        }
    }
    public static async Task UploadTo(HttpClient client, Uri directory, DeviceRecord record) {
            Guid id;
            if(record==null || !Guid.TryParseExact(record.device_id,"D",out id) || !ValidIPv4(record.ip) ||
                String.IsNullOrWhiteSpace(record.hostname) || (record.platform!="windows" && record.platform!="macos")) throw new InvalidOperationException("设备记录无效。");
            using (var mk = new HttpRequestMessage(new HttpMethod("MKCOL"),directory))
            using (var response = await client.SendAsync(mk).ConfigureAwait(false)) {
                if (response.StatusCode != HttpStatusCode.Created && response.StatusCode != HttpStatusCode.MethodNotAllowed)
                    throw new InvalidOperationException("WebDAV 创建目录失败（HTTP "+(int)response.StatusCode+"）。");
            }
            using (var body = new ByteArrayContent(Utf8.GetBytes(Json.Serialize(record)))) {
                body.Headers.ContentType = new MediaTypeHeaderValue("application/json") { CharSet="utf-8" };
                using (var response = await client.PutAsync(new Uri(directory,id.ToString("D")+".json"),body).ConfigureAwait(false)) {
                    if (!response.IsSuccessStatusCode) throw new InvalidOperationException("WebDAV 上传失败（HTTP "+(int)response.StatusCode+"）。");
                }
            }
    }
    public static List<Uri> RecordUrls(string xml, Uri directory, string selfId) {
        var doc=new XmlDocument { XmlResolver=null };
        using(var reader=XmlReader.Create(new StringReader(xml),new XmlReaderSettings {
            DtdProcessing=DtdProcessing.Prohibit, XmlResolver=null, MaxCharactersInDocument=1024*1024
        })) doc.Load(reader);
        var ns=new XmlNamespaceManager(doc.NameTable); ns.AddNamespace("d","DAV:");
        var urls=new List<Uri>(); var seen=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach(XmlNode response in doc.SelectNodes("/d:multistatus/d:response",ns)) {
            var href=response.SelectSingleNode("d:href",ns);
            if(href==null || response.SelectSingleNode("d:propstat/d:prop/d:resourcetype/d:collection",ns)!=null) continue;
            Uri uri;
            if(!Uri.TryCreate(directory,href.InnerText,out uri) || uri.Scheme!=directory.Scheme || uri.Authority!=directory.Authority || uri.Query!="" || uri.Fragment!="") continue;
            string path=Uri.UnescapeDataString(uri.AbsolutePath), folder=directory.AbsolutePath;
            if(!path.StartsWith(folder,StringComparison.Ordinal)) continue;
            string name=path.Substring(folder.Length); Guid id;
            if(!name.EndsWith(".json",StringComparison.OrdinalIgnoreCase) || !Guid.TryParseExact(name.Substring(0,name.Length-5),"D",out id)) continue;
            string key=id.ToString("D");
            if(String.Equals(key,selfId,StringComparison.OrdinalIgnoreCase) || !seen.Add(key)) continue;
            urls.Add(new Uri(directory,key+".json"));
        }
        return urls;
    }
    public static DeviceRecord ParseRecord(string text, string expectedId, string selfId) {
        try {
            var parser=new JavaScriptSerializer();
            var obj=parser.Deserialize<Dictionary<string,object>>(text);
            object rawTime;
            if(!obj.TryGetValue("timestamp",out rawTime) || !(rawTime is int || rawTime is long)) return null;
            var record=parser.Deserialize<DeviceRecord>(text); Guid id;
            if(!Guid.TryParseExact(record.device_id,"D",out id) || !String.Equals(id.ToString("D"),expectedId,StringComparison.OrdinalIgnoreCase) ||
                String.Equals(record.device_id,selfId,StringComparison.OrdinalIgnoreCase) || !ValidIPv4(record.ip) || String.IsNullOrWhiteSpace(record.hostname) ||
                (record.platform!="windows" && record.platform!="macos")) return null;
            record.device_id=id.ToString("D"); return record; // Timestamp is metadata, never a TTL.
        } catch { return null; }
    }
    public static async Task<List<DeviceRecord>> ReadPeersFrom(HttpClient client, Uri directory, string selfId) {
        List<Uri> urls;
        using(var request=new HttpRequestMessage(new HttpMethod("PROPFIND"),directory)) {
            request.Headers.Add("Depth","1");
            request.Content=new StringContent("<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/></d:prop></d:propfind>",Utf8,"application/xml");
            using(var response=await client.SendAsync(request).ConfigureAwait(false)) {
                if((int)response.StatusCode!=207) throw new InvalidOperationException("WebDAV 列出设备失败（HTTP "+(int)response.StatusCode+"）。");
                urls=RecordUrls(await response.Content.ReadAsStringAsync().ConfigureAwait(false),directory,selfId);
            }
        }
        // A malformed/missing individual record must not prevent other peers from being attempted.
        var tasks=urls.Select(async uri=> {
            try {
                using(var response=await client.GetAsync(uri).ConfigureAwait(false)) {
                    if(!response.IsSuccessStatusCode) return null;
                    string text=await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                    if(text.Length>16384) return null;
                    return ParseRecord(text,Path.GetFileNameWithoutExtension(uri.AbsolutePath),selfId);
                }
            } catch { return null; }
        }).ToArray();
        return (await Task.WhenAll(tasks).ConfigureAwait(false)).Where(record=>record!=null).ToList();
    }
    public static async Task<List<DeviceRecord>> ReadPeers(string selfId) {
        using(var client=CreateClient()) return await ReadPeersFrom(client,new Uri(Endpoint),selfId).ConfigureAwait(false);
    }
    public static string SafeError(Exception e) {
        if (e is InvalidOperationException) return e.Message;
        if (e is TaskCanceledException || e is TimeoutException) return "网络请求超时。";
        if (e is HttpRequestException) return "无法连接坚果云 WebDAV，请检查网络。";
        if (e is CryptographicException || e is FileNotFoundException) return "凭据缺失或无法解密，请重新配置 Xink。";
        return "操作失败（"+e.GetType().Name+"）。";
    }
    // Injection points let tests exercise retry/order/fallback without changing real network or Oink.
    public static RunResult Run(Func<string> address, Action<string,long> upload, Func<string> launch, Action<int> delay,
        Func<List<DeviceRecord>> read=null, Func<List<DeviceRecord>,int> connect=null) {
        var r = new RunResult { timestamp=UnixNow(), upload="failed", launch="pending", discovery="not-requested", connection="waiting" };
        var peers=new List<DeviceRecord>();
        try {
            r.ip=address();
            for (int i=1;i<=3;i++) {
                r.attempts=i;
                try { r.timestamp=UnixNow(); upload(r.ip,r.timestamp); r.upload="ok"; r.error=null; break; }
                catch(Exception e) { r.error=SafeError(e); if(i<3) delay(i*1000); }
            }
        } catch(Exception e) { r.error=SafeError(e); }
        if(r.upload=="ok" && read!=null) {
            try { peers=read(); r.devices=peers; r.peers=peers.Count; r.discovery="ok"; }
            catch(Exception e) { r.discovery="failed"; r.discovery_error=SafeError(e); }
        }
        try { r.launch=launch(); } catch(Exception e) { r.launch="failed"; r.error=(r.error==null?"":r.error+"\n")+"无法启动 Oink："+SafeError(e); }
        if((r.launch=="started" || r.launch=="already-running") && connect!=null) {
            try { r.connected=connect(peers); if(r.connected>0) r.connection="connected"; } catch { }
        }
        return r;
    }
    public static string OinkPath() {
        using(var key=Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Oink")) {
            string root=key==null?null:key.GetValue("InstallRoot") as string;
            if(root!=null && File.Exists(Path.Combine(root,"oink.exe"))) return Path.Combine(root,"oink.exe");
        }
        string fallback=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"Oink\oink.exe");
        if(!File.Exists(fallback)) throw new InvalidOperationException("未找到原版 Oink，请先安装 Oink。");
        return fallback;
    }
    static string QuoteArgument(string value) {
        var result=new StringBuilder("\""); int slashes=0;
        foreach(char c in value) {
            if(c=='\\') { slashes++; continue; }
            if(c=='\"') { result.Append('\\',slashes*2+1); result.Append(c); }
            else { result.Append('\\',slashes); result.Append(c); }
            slashes=0;
        }
        result.Append('\\',slashes*2); result.Append('"'); return result.ToString();
    }
    public static bool Agent(string arguments, out string text) {
        text=null;
        string executable;
        try { executable=OinkPath(); } catch { return false; }
        string agent=Path.Combine(Path.GetDirectoryName(executable),"oink-agent.exe");
        if(!File.Exists(agent)) return false;
        try {
            using(var p=Process.Start(new ProcessStartInfo(agent,arguments) {
                UseShellExecute=false, CreateNoWindow=true,
                RedirectStandardOutput=true, RedirectStandardError=true,
                StandardOutputEncoding=Utf8, StandardErrorEncoding=Utf8,
                WorkingDirectory=Path.GetDirectoryName(executable)
            })) {
                var output=p.StandardOutput.ReadToEndAsync();
                var errors=p.StandardError.ReadToEndAsync();
                if(!p.WaitForExit(2000)) { try { p.Kill(); p.WaitForExit(1000); } catch { } return false; }
                if(p.ExitCode!=0 || !output.Wait(500) || !errors.Wait(500)) return false;
                text=output.Result; return true;
            }
        } catch { return false; }
    }
    public static bool BackendReady(string executable) {
        try {
                string text;
                if(!Agent("status",out text)) return false;
                var result=Json.Deserialize<Dictionary<string,object>>(text);
                object rawStatus, rawService;
                if(!result.TryGetValue("status",out rawStatus)) return false;
                var status=rawStatus as Dictionary<string,object>;
                return status!=null && status.TryGetValue("service",out rawService) && String.Equals(rawService as string,"running",StringComparison.OrdinalIgnoreCase);
        } catch { return false; }
    }
    public static List<Dictionary<string,object>> ParseOinkMembers(string text) {
            var root=Json.Deserialize<Dictionary<string,object>>(text);
            var group=root["group"] as Dictionary<string,object>;
            if(group==null) return new List<Dictionary<string,object>>();
            return ((System.Collections.IEnumerable)group["members"]).Cast<object>().OfType<Dictionary<string,object>>().ToList();
    }
    static List<Dictionary<string,object>> OinkMembers() {
        try {
            string text; if(!Agent("devices",out text)) return new List<Dictionary<string,object>>();
            return ParseOinkMembers(text);
        } catch { return new List<Dictionary<string,object>>(); }
    }
    public static int ConnectPeers(List<DeviceRecord> peers) {
        var members=OinkMembers(); string ownIp=null;
        try { ownIp=FindAddress(); } catch { }
        foreach(var peer in peers) {
            if(!ValidIPv4(peer.ip) || peer.ip==ownIp) continue;
            string ignored;
            var known=members.Where(m=> {
                var device=m["device"] as Dictionary<string,object>;
                return !(bool)m["is_self"] && device!=null && String.Equals(NormalizeHostname((string)device["name"]),NormalizeHostname(peer.hostname),StringComparison.OrdinalIgnoreCase);
            }).ToList();
            if(known.Count==1) {
                var device=(Dictionary<string,object>)known[0]["device"];
                // Oink keeps the trusted member address and performs its native connection handshake.
                Agent("call set_member_address "+QuoteArgument(Json.Serialize(new {device=(string)device["id"],address=peer.ip+":47470"})),out ignored);
            } else {
                Agent("query-address "+peer.ip,out ignored);
            }
        }
        if(peers.Count>0) Thread.Sleep(600);
        return OinkMembers().Count(m=> {
            object state; var s=m.TryGetValue("state",out state)?state as Dictionary<string,object>:null;
            return !(bool)m["is_self"] && s!=null && (string)s["type"]=="online" && m["link"]!=null;
        });
    }
    static string NormalizeHostname(string hostname) {
        string value=(hostname??"").TrimEnd('.');
        return value.EndsWith(".local",StringComparison.OrdinalIgnoreCase)?value.Substring(0,value.Length-6):value;
    }
    public static string EnsureOink(Func<bool> ready, Action<bool> start, Action<int> delay) {
        if(ready()) return "already-running";
        try {
            start(true);
            // Only bounded startup checks; nothing stays resident after this invocation.
            for(int i=0;i<4;i++) { delay(500); if(ready()) return "started"; }
        } catch { }
        start(false);
        return "fallback-ui";
    }
    public static string LaunchOink() {
        string exe=OinkPath();
        return EnsureOink(()=>BackendReady(exe),background=> {
            var info=new ProcessStartInfo(exe,background?"--autostart":"") {
                UseShellExecute=!background, CreateNoWindow=background,
                WorkingDirectory=Path.GetDirectoryName(exe)
            };
            using(var p=Process.Start(info)) { if(p==null) throw new InvalidOperationException("无法创建 Oink 进程。"); }
        },Thread.Sleep);
    }
    static void WriteResult(string name, object result) {
        try { Directory.CreateDirectory(Home); File.WriteAllText(Path.Combine(Home,name),Json.Serialize(result),Utf8); } catch { }
    }
    static void ShowUploadSuccess(RunResult result) {
        Application.EnableVisualStyles();
        using(var card=new NotificationCard(result)) Application.Run(card);
    }
    [STAThread]
    public static int Main(string[] args) {
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        if(args.Length==1 && args[0]=="--configure-stdin") {
            try { SaveCredential(Console.ReadLine(),Console.ReadLine()); return 0; } catch { return 2; }
        }
        if(args.Length==1 && args[0]=="--verify") {
            try {
                string id=DeviceId();
                using(var client=CreateClient()) using(var response=client.GetAsync(new Uri(new Uri(Endpoint),id+".json")).GetAwaiter().GetResult()) {
                    response.EnsureSuccessStatusCode(); var bytes=response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();
                    var record=ParseRecord(Utf8.GetString(bytes),id,"");
                    bool bom=bytes.Length>=3 && bytes[0]==239 && bytes[1]==187 && bytes[2]==191;
                    bool valid=!bom && record!=null && record.ip==FindAddress() && record.platform=="windows";
                    WriteResult("verification.json",new { ok=valid,record=record,bom=bom,bytes=bytes.Length }); return valid?0:3;
                }
            } catch(Exception e) { WriteResult("verification.json",new {ok=false,error=SafeError(e)}); return 3; }
        }
        if(args.Length!=0) return 2;
        // Serialize simultaneous clicks, but each click still gets its own upload.
        using(var mutex=new Mutex(false,@"Local\Xink-"+Environment.UserName)) {
            bool acquired=false;
            try {
                try { acquired=mutex.WaitOne(TimeSpan.FromSeconds(90)); } catch(AbandonedMutexException) { acquired=true; }
                if(!acquired) {
                    LaunchOink(); MessageBox.Show("另一个 Xink 尚未完成，本次未上传。请稍后重试。","Xink",MessageBoxButtons.OK,MessageBoxIcon.Warning); return 1;
                }
                DeviceRecord self=null;
                var r=Run(()=>{self=LocalRecord(FindAddress());return self.ip;},
                    (ip,ts)=>{self.timestamp=ts;UploadOnce(self).GetAwaiter().GetResult();},LaunchOink,Thread.Sleep,
                    ()=>ReadPeers(self.device_id).GetAwaiter().GetResult(),ConnectPeers);
                if(self!=null) r.device_id=self.device_id;
                WriteResult("last-run.json",r);
                mutex.ReleaseMutex(); acquired=false;
                if(r.error!=null) MessageBox.Show(r.error+"\n\n"+(r.launch=="failed"?"请手动打开原版 Oink。":r.launch=="fallback-ui"?"已打开 Oink 主界面，请检查后台状态；可稍后再次点击 Xink 重试上传。":"Oink 后台已启动；可稍后再次点击 Xink 重试上传。"),"Xink",MessageBoxButtons.OK,MessageBoxIcon.Warning);
                else if(r.upload=="ok") ShowUploadSuccess(r);
                return r.upload=="ok" && r.launch!="failed"?0:1;
            } catch(Exception e) { MessageBox.Show("Xink："+SafeError(e),"Xink",MessageBoxButtons.OK,MessageBoxIcon.Warning); return 1; }
            finally { if(acquired) mutex.ReleaseMutex(); }
        }
    }
}
}
