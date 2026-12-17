using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace Xink {
public sealed class NotificationCard : Form {
    readonly System.Windows.Forms.Timer timer=new System.Windows.Forms.Timer { Interval=20 };
    readonly Stopwatch lifetime=new Stopwatch();
    readonly List<Font> fonts=new List<Font>();
    readonly int duration;
    readonly bool preview;
    readonly float scale;
    readonly Color accent, badgeBackground;
    readonly int statusIcon, progressY;
    Image appImage;
    float remaining=1;

    public NotificationCard(RunResult result, int durationMs=3000, bool previewWindow=false) {
        preview=previewWindow;
        duration=durationMs;
        bool ready=result.launch=="started" || result.launch=="already-running";
        bool connected=ready && result.connected>0;
        statusIcon=!ready?0:connected?2:1;
        var devices=result.devices??new List<DeviceRecord>();
        int visibleRows=Math.Max(1,Math.Min(3,devices.Count));
        int listHeight=visibleRows*94-10;
        int footerY=146+listHeight+14;
        progressY=footerY+26;
        accent=!ready?Color.FromArgb(162,111,40):connected?Color.FromArgb(35,132,105):Color.FromArgb(52,115,180);
        badgeBackground=!ready?Color.FromArgb(250,241,222):connected?Color.FromArgb(229,245,237):Color.FromArgb(232,241,252);
        Text="Xink - "+(!ready?"待检查":connected?"已连接":"已就绪");
        FormBorderStyle=FormBorderStyle.None;
        StartPosition=FormStartPosition.Manual;
        AutoScaleMode=AutoScaleMode.None;
        BackColor=Color.FromArgb(251,252,254);
        ShowInTaskbar=preview; TopMost=true; DoubleBuffered=true;
        using(var g=CreateGraphics()) scale=g.DpiX/96f;
        ClientSize=new Size(S(430),S(progressY+7));
        var area=Screen.PrimaryScreen.WorkingArea;
        Location=new Point(area.Left+(area.Width-Width)/2,area.Top+(area.Height-Height)/2);
        using(var path=Rounded(new RectangleF(0,0,Width,Height),S(20))) Region=new Region(path);

        using(var stream=Assembly.GetExecutingAssembly().GetManifestResourceStream("Xink.Notification.png"))
        if(stream!=null) using(var source=Image.FromStream(stream)) appImage=new Bitmap(source);
        if(appImage!=null) Controls.Add(new PictureBox {Image=appImage,SizeMode=PictureBoxSizeMode.Zoom,BackColor=Color.Transparent,Bounds=Box(18,15,44,44)});
        AddText("Xink",68,18,150,24,11,FontStyle.Bold,Color.FromArgb(40,46,57),"Segoe UI");
        AddText("设备互联",69,42,150,17,8,FontStyle.Regular,Color.FromArgb(138,145,157));
        var badge=AddText(!ready?"待检查":connected?"已连接":"已就绪",310,23,64,24,8.5f,FontStyle.Regular,accent);
        badge.TextAlign=ContentAlignment.MiddleCenter;

        var closeFont=MakeFont("Segoe UI",12,FontStyle.Regular);
        var close=new Button {Text="×",AccessibleName="关闭通知",Bounds=Box(386,23,24,24),FlatStyle=FlatStyle.Flat,
            TabStop=false,Font=closeFont,ForeColor=Color.FromArgb(140,148,160),BackColor=Color.FromArgb(241,243,247),Cursor=Cursors.Hand};
        close.FlatAppearance.BorderSize=0;
        close.FlatAppearance.MouseOverBackColor=Color.FromArgb(228,232,239);
        using(var path=Rounded(new RectangleF(0,0,close.Width,close.Height),S(12))) close.Region=new Region(path);
        close.Click+=(sender,e)=>Close(); Controls.Add(close);

        string title=!ready?"需要检查一下":connected?"已连接，准备就绪":"本机已就绪";
        string detail=!ready?"已打开 Oink 主界面，请检查后台状态。":connected?"已连接 "+result.connected+" 台设备，可以开始使用。":
            result.discovery=="failed"?"IP 已发布，暂未读到其他设备记录。":"IP 已发布，等待另一台设备主动连接。";
        AddText(title,59,77,349,34,17,FontStyle.Bold,Color.FromArgb(31,38,49));
        AddText(detail,23,115,384,23,9,FontStyle.Regular,Color.FromArgb(112,123,140));
        var list=new Panel {Bounds=Box(22,146,386,listHeight),BackColor=Color.Transparent,AutoScroll=devices.Count>3};
        Controls.Add(list);
        int rows=Math.Max(1,devices.Count);
        for(int i=0;i<rows;i++) {
            var row=new Panel {Bounds=new Rectangle(0,S(i*94),list.ClientSize.Width-(devices.Count>3?SystemInformation.VerticalScrollBarWidth:0),S(84)),BackColor=Color.FromArgb(241,244,249)};
            using(var path=Rounded(new RectangleF(0,0,row.Width,row.Height),S(11))) row.Region=new Region(path);
            list.Controls.Add(row);
            int width=(int)(row.Width/scale)-28;
            if(devices.Count==0) {
                AddText("暂无对方设备记录",14,17,width,25,10,FontStyle.Bold,Color.FromArgb(86,103,126),parent:row);
                AddText("对方发布后，再次点击 Xink 即可查看。",14,47,width,23,8.5f,FontStyle.Regular,Color.FromArgb(135,146,161),parent:row);
            } else {
                var device=devices[i];
                AddText(device.hostname,14,7,width-80,22,9.5f,FontStyle.Bold,Color.FromArgb(70,86,108),parent:row);
                var platform=AddText(device.platform=="macos"?"macOS":"Windows",width-66,8,80,20,8,FontStyle.Regular,Color.FromArgb(145,154,168),parent:row);
                platform.TextAlign=ContentAlignment.MiddleRight;
                AddText(device.ip,14,29,width,29,14,FontStyle.Bold,Color.FromArgb(40,58,82),"Segoe UI",row);
                AddText(RecordTime(device.timestamp),14,58,width,19,8,FontStyle.Regular,Color.FromArgb(130,142,160),parent:row);
            }
        }
        AddText(result.discovery=="ok"?"本机已发布 · 对方记录已读取":"本机 IP 已发布",24,footerY,253,18,8,FontStyle.Regular,Color.FromArgb(148,157,170));
        var countdown=AddText("3 秒后自动关闭",284,footerY,122,18,8,FontStyle.Regular,Color.FromArgb(148,157,170));
        countdown.TextAlign=ContentAlignment.MiddleRight;
        timer.Tick+=(sender,e)=> {
            remaining=Math.Max(0,1-(float)lifetime.Elapsed.TotalMilliseconds/duration);
            if(remaining<=0) { timer.Stop(); Close(); }
            else Invalidate(Box(22,progressY-1,386,3));
        };
        Shown+=(sender,e)=> {lifetime.Start();timer.Start();};
    }
    static string RecordTime(long timestamp) {
        try {return "记录更新  "+new DateTime(1970,1,1,0,0,0,DateTimeKind.Utc).AddSeconds(timestamp).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss");}
        catch(ArgumentOutOfRangeException) {return "记录更新时间未知";}
    }
    int S(float value) { return (int)Math.Round(value*scale); }
    Rectangle Box(int x,int y,int w,int h) {return new Rectangle(S(x),S(y),S(w),S(h));}
    Font MakeFont(string family,float size,FontStyle style) {
        var font=new Font(family,size,style,GraphicsUnit.Point);fonts.Add(font);return font;
    }
    Label AddText(string text,int x,int y,int w,int h,float size,FontStyle style,Color color,string family="Microsoft YaHei UI",Control parent=null) {
        var label=new Label {Text=text,Bounds=Box(x,y,w,h),Font=MakeFont(family,size,style),ForeColor=color,
            BackColor=Color.Transparent,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft};
        (parent??this).Controls.Add(label);return label;
    }
    static GraphicsPath Rounded(RectangleF bounds,float radius) {
        var path=new GraphicsPath();float d=radius*2;
        path.AddArc(bounds.Left,bounds.Top,d,d,180,90);path.AddArc(bounds.Right-d,bounds.Top,d,d,270,90);
        path.AddArc(bounds.Right-d,bounds.Bottom-d,d,d,0,90);path.AddArc(bounds.Left,bounds.Bottom-d,d,d,90,90);path.CloseFigure();return path;
    }
    protected override bool ShowWithoutActivation {get{return !preview;}}
    protected override CreateParams CreateParams {
        get {var cp=base.CreateParams;if(!preview)cp.ExStyle|=0x08000000|0x00000080;cp.ClassStyle|=0x00020000;return cp;}
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);var g=e.Graphics;g.SmoothingMode=SmoothingMode.AntiAlias;
        using(var path=Rounded(new RectangleF(.5f,.5f,Width-1,Height-1),S(20)))
        using(var pen=new Pen(Color.FromArgb(224,229,237))) g.DrawPath(pen,path);
        using(var path=Rounded(Box(310,23,64,24),S(12)))
        using(var brush=new SolidBrush(badgeBackground)) g.FillPath(brush,path);
        using(var brush=new SolidBrush(badgeBackground)) g.FillEllipse(brush,Box(23,82,27,27));
        using(var pen=new Pen(accent,Math.Max(1.5f,1.6f*scale))) {
            pen.StartCap=LineCap.Round;pen.EndCap=LineCap.Round;pen.LineJoin=LineJoin.Round;
            if(statusIcon==2) g.DrawLines(pen,new[]{new Point(S(30),S(95)),new Point(S(35),S(100)),new Point(S(43),S(90))});
            else if(statusIcon==1) {g.DrawEllipse(pen,Box(29,88,15,15));g.DrawLine(pen,S(36),S(91),S(36),S(96));g.DrawLine(pen,S(36),S(96),S(40),S(98));}
            else {g.DrawLine(pen,S(36),S(88),S(36),S(97));g.DrawLine(pen,S(36),S(101),S(36),S(102));}
        }
        using(var pen=new Pen(Color.FromArgb(230,235,242),S(2))) g.DrawLine(pen,S(23),S(progressY),S(407),S(progressY));
        using(var pen=new Pen(Color.FromArgb(130,181,220),S(2))) g.DrawLine(pen,S(23),S(progressY),S(23)+S(384)*remaining,S(progressY));
    }
    protected override void Dispose(bool disposing) {
        if(disposing) { timer.Dispose();if(appImage!=null) appImage.Dispose();foreach(var font in fonts)font.Dispose(); }
        base.Dispose(disposing);
    }
}
}
