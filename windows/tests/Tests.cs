using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Collections.Concurrent;
using System.Web.Script.Serialization;
using System.Threading;
using System.Threading.Tasks;
using Xink;

class FakeDav : HttpMessageHandler {
    public int DirectoryCode=201, PutCode=201;
    public List<string> Calls=new List<string>();
    public byte[] Body;
    public string ContentType;
    public string Listing=null;
    public string Depth;
    public ConcurrentDictionary<string,byte[]> Records=new ConcurrentDictionary<string,byte[]>();
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage r,CancellationToken t) {
        Calls.Add(r.Method+" "+r.RequestUri.AbsolutePath);
        if(r.Method.Method=="PROPFIND") {
            Depth=r.Headers.GetValues("Depth").Single();
            string xml=Listing ?? "<d:multistatus xmlns:d=\"DAV:\">"+String.Join("",Records.Keys.Select(path=>"<d:response><d:href>"+path+"</d:href></d:response>"))+"</d:multistatus>";
            return new HttpResponseMessage((HttpStatusCode)207) {Content=new StringContent(xml)};
        }
        if(r.Method.Method=="GET") {
            byte[] value;
            return Records.TryGetValue(r.RequestUri.AbsolutePath,out value)?new HttpResponseMessage(HttpStatusCode.OK) {Content=new ByteArrayContent(value)}:new HttpResponseMessage(HttpStatusCode.NotFound);
        }
        if(r.Content!=null) {
            Body=await r.Content.ReadAsByteArrayAsync(); ContentType=r.Content.Headers.ContentType.ToString();
            if(PutCode<300) Records[r.RequestUri.AbsolutePath]=Body;
        }
        return new HttpResponseMessage((HttpStatusCode)(r.Method.Method=="MKCOL"?DirectoryCode:PutCode));
    }
}
class Tests {
    const string Self="11111111-1111-4111-8111-111111111111", Peer="22222222-2222-4222-8222-222222222222";
    static readonly Uri Directory=new Uri("https://example.test/dav/xink/");
    static DeviceRecord Record(string id=Self,string platform="windows",string ip="10.192.2.10") {
        return new DeviceRecord {device_id=id,hostname=platform=="windows"?"Test-Windows":"Test-Mac",platform=platform,ip=ip,timestamp=1};
    }
    static int count;
    static void Check(bool ok,string name) { if(!ok) throw new Exception(name); count++; Console.WriteLine("PASS "+name); }
    static void DavTest(int directory,int put,bool success,int expectedCalls) {
        var fake=new FakeDav {DirectoryCode=directory,PutCode=put}; bool ok=true;
        using(var client=new HttpClient(fake)) {
            try { Program.UploadTo(client,Directory,Record()).GetAwaiter().GetResult(); }
            catch(InvalidOperationException) { ok=false; }
        }
        Check(ok==success && fake.Calls.Count==expectedCalls,"DAV status "+directory+"/"+put);
        Check(fake.Calls[0]=="MKCOL /dav/xink/","MKCOL targets shared directory");
        if(fake.Body!=null) {
            Check(fake.Calls[1]=="PUT /dav/xink/"+Self+".json","PUT targets own UUID file");
            Check(Encoding.UTF8.GetString(fake.Body)==new JavaScriptSerializer().Serialize(Record()) && fake.Body[0]==123,"exact shared protocol UTF-8 JSON without BOM");
            Check(fake.ContentType=="application/json; charset=utf-8","JSON content type");
        }
    }
    static int Main() {
        foreach(string ip in new[]{"192.0.2.20","0.0.0.0","255.255.255.255","10.192.2.10"}) Check(Program.ValidIPv4(ip),"legal IPv4 "+ip);
        foreach(string ip in new[]{"127.1","0x0a.192.1.1","10.192.1.256","10.192.1.-1","010.192.1.1","10.192.1.1 ","::1","example.com","10.192.1.1/16"}) Check(!Program.ValidIPv4(ip),"invalid IPv4 "+ip);
        foreach(string ip in new[]{"10.192.0.0","10.192.255.255","10.192.2.10"}) Check(Program.IsCampus(IPAddress.Parse(ip)),"accept "+ip);
        foreach(string ip in new[]{"10.191.255.255","10.193.0.0","198.18.0.1","192.168.1.1","127.0.0.1","::ffff:10.192.1.1"}) Check(!Program.IsCampus(IPAddress.Parse(ip)),"reject "+ip);
        DavTest(201,201,true,2); DavTest(405,204,true,2); DavTest(403,201,false,1); DavTest(201,500,false,2); DavTest(301,201,false,1);
        var events=new List<string>(); int tries=0;
        var result=Program.Run(()=>{events.Add("address");return "10.192.1.2";},(ip,ts)=>{events.Add("upload");tries++;if(tries<3)throw new HttpRequestException();},()=>{events.Add("launch");return "started";},ms=>events.Add("delay:"+ms));
        Check(result.upload=="ok" && result.attempts==3 && result.error==null && events.Last()=="launch","transient failure retries then launches");
        Check(events.Contains("delay:1000") && events.Contains("delay:2000"),"bounded backoff");
        int launches=0;
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{throw new TaskCanceledException();},()=>{launches++;return "started";},ms=>{});
        Check(result.attempts==3 && result.upload=="failed" && launches==1 && result.launch=="started" && result.error!=null,"exhausted retries still launch Oink");
        result=Program.Run(()=>{throw new InvalidOperationException("no Wi-Fi");},(ip,ts)=>{throw new Exception("must not upload");},()=>"already-running",ms=>{throw new Exception("must not retry address");});
        Check(result.attempts==0 && result.launch=="already-running" && result.error=="no Wi-Fi","missing Wi-Fi never uploads stale IP, still checks Oink");
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{},()=>{throw new Exception();},ms=>{});
        Check(result.launch=="failed" && result.error!=null,"Oink launch failure reported");
        Check(Math.Abs(Program.UnixNow()-DateTimeOffset.UtcNow.ToUnixTimeSeconds())<2,"Unix seconds use UTC");
        var starts=new List<bool>(); int checks=0;
        Check(Program.EnsureOink(()=>true,b=>starts.Add(b),ms=>{})=="already-running" && starts.Count==0,"ready backend does not open UI or start duplicate process");
        Check(Program.EnsureOink(()=>++checks>=3,b=>starts.Add(b),ms=>{})=="started" && starts.SequenceEqual(new[]{true}),"background launch waits for backend readiness");
        starts.Clear(); checks=0;
        Check(Program.EnsureOink(()=>{checks++;return false;},b=>starts.Add(b),ms=>{})=="fallback-ui" && starts.SequenceEqual(new[]{true,false}) && checks==5,"unready backend opens UI after bounded checks");
        starts.Clear();
        Check(Program.EnsureOink(()=>false,b=>{starts.Add(b);if(b)throw new Exception();},ms=>{})=="fallback-ui" && starts.SequenceEqual(new[]{true,false}),"background launch exception falls back to UI");
        var serializer=new JavaScriptSerializer();
        var old=Record(Peer,"macos","192.0.2.20");
        string peerJson=serializer.Serialize(old);
        Check(Program.ParseRecord(peerJson,Peer,Self)!=null,"old timestamp and peer outside local /16 are accepted");
        Check(Program.ParseRecord(peerJson,Self,Self)==null,"record body must match UUID filename");
        Check(Program.ParseRecord(peerJson,Peer,Peer)==null,"self UUID is rejected");
        Check(Program.ParseRecord(peerJson.Replace("192.0.2.20","10.193.249.999"),Peer,Self)==null,"invalid record IP rejected");
        Check(Program.ParseRecord(peerJson.Replace("macos","linux"),Peer,Self)==null,"unsupported platform rejected");
        Check(Program.ParseRecord(peerJson.Replace("\"timestamp\":1","\"timestamp\":\"1\""),Peer,Self)==null,"timestamp must be numeric");
        Check(Program.ParseRecord("broken json",Peer,Self)==null,"malformed record rejected");
        string xml="<d:multistatus xmlns:d=\"DAV:\">"+String.Join("",new[]{
            "/dav/xink/"+Self+".json", "/dav/xink/"+Peer+".json", "/dav/xink/"+Peer+".json",
            "https://attacker.test/dav/xink/"+Peer+".json", "/dav/other/"+Peer+".json",
            "/dav/xink/nested/"+Peer+".json", "/dav/xink/not-a-uuid.json"
        }.Select(href=>"<d:response><d:href>"+href+"</d:href></d:response>"))+"</d:multistatus>";
        var urls=Program.RecordUrls(xml,Directory,Self);
        Check(urls.Count==1 && urls[0].AbsolutePath=="/dav/xink/"+Peer+".json","listing excludes self, duplicates, nested paths and foreign hosts");
        bool blocked=false;
        try { Program.RecordUrls("<!DOCTYPE x [<!ENTITY x SYSTEM 'file:///C:/Windows/win.ini'>]><x>&x;</x>",Directory,Self); } catch {blocked=true;}
        Check(blocked,"DAV XML external entities are disabled");
        foreach(bool windowsFirst in new[]{true,false}) {
            var dav=new FakeDav();
            using(var client=new HttpClient(dav)) {
                var first=windowsFirst?Record():old; var second=windowsFirst?old:Record();
                Program.UploadTo(client,Directory,first).GetAwaiter().GetResult();
                var initial=Program.ReadPeersFrom(client,Directory,first.device_id).GetAwaiter().GetResult();
                Check(initial.Count==0,"first device starts alone: "+windowsFirst);
                Program.UploadTo(client,Directory,second).GetAwaiter().GetResult();
                var later=Program.ReadPeersFrom(client,Directory,second.device_id).GetAwaiter().GetResult();
                Check(later.Count==1 && later[0].device_id==first.device_id,"later device finds first device: "+windowsFirst);
                Check(dav.Records.Count==2 && dav.Depth=="1","independent files survive both startup orders");
            }
        }
        events.Clear();
        result=Program.Run(()=>{events.Add("address");return "10.192.1.2";},(ip,ts)=>events.Add("publish"),()=>{events.Add("launch");return "started";},ms=>{},
            ()=>{events.Add("read");return new List<DeviceRecord>{old};},peers=>{events.Add("connect");return 1;});
        Check(String.Join(",",events)=="address,publish,read,launch,connect" && result.connection=="connected" && result.devices.Count==1 && result.devices[0].hostname==old.hostname && result.devices[0].ip==old.ip && result.devices[0].timestamp==old.timestamp,"publish/read/connect order preserves remote name, IP and record update time for notification");
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{},()=>"started",ms=>{},()=>new List<DeviceRecord>(),peers=>0);
        Check(result.error==null && result.launch=="started" && result.connection=="waiting","no peers is normal ready/waiting state");
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{},()=>"started",ms=>{},()=>new List<DeviceRecord>{old},peers=>{throw new TimeoutException();});
        Check(result.error==null && result.connection=="waiting","offline peers end silently");
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{},()=>"started",ms=>{},()=>{throw new HttpRequestException();},peers=>0);
        Check(result.launch=="started" && result.discovery=="failed" && result.error==null,"listing failure still starts local Oink");
        bool readCalled=false;
        result=Program.Run(()=>"10.192.1.2",(ip,ts)=>{throw new HttpRequestException();},()=>"started",ms=>{},()=>{readCalled=true;return new List<DeviceRecord>();},peers=>0);
        Check(!readCalled && result.launch=="started","never reads peers before a successful publish");
        Check(Program.ParseOinkMembers("{\"group\":{\"members\":[{\"is_self\":false,\"device\":{\"name\":\"Test-Mac\"},\"state\":{\"type\":\"online\"},\"link\":{}}]}}").Count==1,"native member JSON array is parsed correctly");
        Console.WriteLine("Total: "+count+" checks passed"); return 0;
    }
}
