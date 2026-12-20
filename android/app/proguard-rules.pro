# R8 Full Mode (AGP 9.x) 会裁剪未直接引用的 ComponentRegistrar 无参构造函数，
# 导致 ML Kit 启动时 ComponentDiscovery 反射失败并跳过 TextRegistrar / BarcodeRegistrar 等注册。
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
    public java.util.List getComponents();
}
-keep,allowshrinking interface com.google.firebase.components.ComponentRegistrar
