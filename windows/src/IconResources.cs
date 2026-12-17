using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;

// Copy the original PE icon resource bytes, including every resolution and PNG frame.
// ExtractAssociatedIcon only returns one small system-selected image.
public static class IconResources {
    delegate bool EnumName(IntPtr module, IntPtr type, IntPtr name, IntPtr parameter);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr LoadLibraryEx(string path, IntPtr file, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool EnumResourceNames(IntPtr module, IntPtr type, EnumName callback, IntPtr parameter);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr FindResource(IntPtr module, IntPtr name, IntPtr type);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr LoadResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")]
    static extern IntPtr LockResource(IntPtr resource);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint SizeofResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")]
    static extern bool FreeLibrary(IntPtr module);
    [DllImport("shell32.dll")]
    static extern void SHChangeNotify(uint change, uint flags, IntPtr item1, IntPtr item2);

    static byte[] Read(IntPtr module, IntPtr name, int type) {
        IntPtr resource=FindResource(module,name,(IntPtr)type);
        if(resource==IntPtr.Zero) throw new InvalidDataException("Icon resource missing.");
        int length=checked((int)SizeofResource(module,resource));
        IntPtr pointer=LockResource(LoadResource(module,resource));
        if(pointer==IntPtr.Zero || length==0) throw new InvalidDataException("Empty icon resource.");
        byte[] data=new byte[length]; Marshal.Copy(pointer,data,0,length); return data;
    }
    public static string[] Extract(string executable, string output) {
        IntPtr module=LoadLibraryEx(executable,IntPtr.Zero,0x22); // data + image resource, no code execution
        if(module==IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try {
            byte[] group=null;
            var images=new List<byte[]>();
            EnumName callback=delegate(IntPtr m,IntPtr t,IntPtr n,IntPtr p) {
                if(group==null) {
                    group=Read(m,n,14);
                    int count=BitConverter.ToUInt16(group,4);
                    if(group.Length<6+14*count) throw new InvalidDataException("Invalid icon group.");
                    for(int i=0;i<count;i++) images.Add(Read(m,(IntPtr)BitConverter.ToUInt16(group,6+14*i+12),3));
                }
                return true;
            };
            EnumResourceNames(module,(IntPtr)14,callback,IntPtr.Zero);
            GC.KeepAlive(callback);
            if(group==null || images.Count==0) throw new InvalidDataException("No icon group found.");
            var sizes=new List<string>();
            using(var writer=new BinaryWriter(File.Create(output))) {
                writer.Write((ushort)0); writer.Write((ushort)1); writer.Write((ushort)images.Count);
                int offset=6+16*images.Count;
                for(int i=0;i<images.Count;i++) {
                    int entry=6+14*i;
                    if(BitConverter.ToUInt32(group,entry+8)!=images[i].Length) throw new InvalidDataException("Icon length mismatch.");
                    writer.Write(group,entry,12); writer.Write(offset); offset+=images[i].Length;
                    sizes.Add((group[entry]==0?256:(int)group[entry])+"x"+(group[entry+1]==0?256:(int)group[entry+1]));
                }
                foreach(var bytes in images) writer.Write(bytes);
            }
            return sizes.ToArray();
        } finally { FreeLibrary(module); }
    }
    public static void RefreshShellIcons() { SHChangeNotify(0x08000000,0,IntPtr.Zero,IntPtr.Zero); }
}
