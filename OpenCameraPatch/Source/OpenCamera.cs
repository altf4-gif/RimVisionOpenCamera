using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using HarmonyLib;
using Verse;
using Verse.AI;

namespace RimVisionOpenCamera
{
    public sealed class OpenCameraMod : Mod
    {
        internal const string Tag = "[RimVisionOpenCamera] ";
        internal static Assembly Rim3D;
        internal static MemberInfo CurrentMember;
        internal static MethodInfo RequestOverviewStatic;

        public OpenCameraMod(ModContentPack content) : base(content)
        {
            LongEventHandler.ExecuteWhenFinished(Init);
        }

        internal static IEnumerable<Type> SafeTypes(Assembly a)
        {
            try { return a.GetTypes(); }
            catch (ReflectionTypeLoadException e) { return e.Types.Where(t => t != null); }
        }

        private static void Init()
        {
            try
            {
                Rim3D = AppDomain.CurrentDomain.GetAssemblies().FirstOrDefault(a => a.GetName().Name == "Recovery.Rim3D")
                     ?? AppDomain.CurrentDomain.GetAssemblies().FirstOrDefault(a => a.GetType("Recovery.Rim3D.JobDriver_Rim3DControl", false) != null);
                if (Rim3D == null) { Log.Error(Tag + "Recovery.Rim3D ne naydena. RimVision vklyuchen i stoit VYSHE etogo moda?"); return; }

                var harmony = new Harmony("altf4.rimvision.opencamera");
                var patched = new List<string>();

                try
                {
                    var startJobs = typeof(Pawn_JobTracker).GetMethods(BindingFlags.Public | BindingFlags.Instance)
                        .Where(m => m.Name == "StartJob" && m.GetParameters().Length > 0
                                 && m.GetParameters()[0].ParameterType == typeof(Job)
                                 && m.GetParameters()[0].Name == "newJob");
                    foreach (var m in startJobs)
                    {
                        harmony.Patch(m, new HarmonyMethod(typeof(OpenCameraMod), nameof(BlockControlJobStart)));
                        patched.Add("Pawn_JobTracker.StartJob");
                    }
                }
                catch (Exception e) { Log.Warning(Tag + "StartJob: " + e.Message); }

                var driver = Rim3D.GetType("Recovery.Rim3D.JobDriver_Rim3DControl", false);
                if (driver != null)
                {
                    var m = driver.GetMethod("TryMakePreToilReservations", BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly);
                    if (m != null && m.ReturnType == typeof(bool))
                    {
                        harmony.Patch(m, new HarmonyMethod(typeof(OpenCameraMod), nameof(BlockBoolResult)));
                        patched.Add("JobDriver_Rim3DControl.TryMakePreToilReservations");
                    }
                }

                string[] blockNames = { "RequestControl", "TogglePerspective", "SwitchPerspective", "ToggleFirstPerson", "EnterFirstPerson" };
                foreach (var t in SafeTypes(Rim3D))
                {
                    MethodInfo[] methods;
                    try { methods = t.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly); }
                    catch { continue; }
                    foreach (var m in methods)
                    {
                        if (m.IsAbstract || m.ContainsGenericParameters || Array.IndexOf(blockNames, m.Name) < 0) continue;
                        try
                        {
                            var prefix = m.ReturnType == typeof(bool)
                                ? new HarmonyMethod(typeof(OpenCameraMod), nameof(BlockBoolResult))
                                : new HarmonyMethod(typeof(OpenCameraMod), nameof(BlockVoid));
                            harmony.Patch(m, prefix);
                            patched.Add(t.Name + "." + m.Name);
                        }
                        catch (Exception e) { Log.Warning(Tag + "patch " + t.Name + "." + m.Name + ": " + e.Message); }
                    }
                }

                var api = SafeTypes(Rim3D).FirstOrDefault(t => t.Name == "RimVisionApi");
                if (api != null)
                {
                    CurrentMember = FindMember(api, "Current");
                    RequestOverviewStatic = api.GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Static)
                        .FirstOrDefault(m => m.Name == "RequestOverview" && m.GetParameters().All(p => p.IsOptional));
                }
                if (CurrentMember == null || RequestOverviewStatic == null)
                    Log.Warning(Tag + "API: Current=" + (CurrentMember != null) + ", RequestOverview=" + (RequestOverviewStatic != null));

                SettingsGuard.Enforce();
                Log.Message(Tag + "gotovo: patchey " + patched.Count + " [" + string.Join(", ", patched.ToArray()) + "]; " + SettingsGuard.Summary);
            }
            catch (Exception e) { Log.Error(Tag + "init: " + e); }
        }

        internal static MemberInfo FindMember(Type t, string name)
        {
            if (t == null) return null;
            const BindingFlags F = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static;
            var p = t.GetProperty(name, F);
            if (p != null) return p;
            return t.GetField(name, F);
        }

        internal static object GetMemberValue(MemberInfo m, object obj)
        {
            var p = m as PropertyInfo;
            if (p != null) return p.GetValue(obj, null);
            return ((FieldInfo)m).GetValue(obj);
        }

        internal static void InvokeOverview(MethodInfo m, object target)
        {
            var ps = m.GetParameters();
            var args = new object[ps.Length];
            for (int i = 0; i < ps.Length; i++) args[i] = ps[i].DefaultValue;
            m.Invoke(target, args);
        }

        private static bool BlockControlJobStart(Job newJob)
        {
            if (newJob != null && newJob.def != null && newJob.def.defName == "Recovery_Rim3DControl") return false;
            return true;
        }

        private static bool BlockBoolResult(ref bool __result) { __result = false; return false; }
        private static bool BlockVoid() { return false; }
    }

    public sealed class OpenCameraGameComponent : GameComponent
    {
        private DateTime _lastOverview = DateTime.MinValue;
        private bool _failedLogged;
        private MemberInfo _stateMember;
        private MemberInfo _fpMember;
        private Type _curType;

        public OpenCameraGameComponent(Game game) { }

        public override void FinalizeInit() { SettingsGuard.Enforce(); }

        public override void GameComponentUpdate()
        {
            try { SettingsGuard.Enforce(); ForceOverview(); }
            catch (Exception e)
            {
                if (!_failedLogged) { _failedLogged = true; Log.Warning(OpenCameraMod.Tag + "update: " + e.Message); }
            }
        }

        private void ForceOverview()
        {
            if (OpenCameraMod.CurrentMember == null) return;
            var cur = OpenCameraMod.GetMemberValue(OpenCameraMod.CurrentMember, null);
            if (cur == null) return;

            if (_curType != cur.GetType())
            {
                _curType = cur.GetType();
                _stateMember = null;
                _fpMember = OpenCameraMod.FindMember(_curType, "FirstPerson");
                if (_fpMember == null)
                {
                    _stateMember = OpenCameraMod.FindMember(_curType, "State");
                    if (_stateMember != null)
                    {
                        var st = OpenCameraMod.GetMemberValue(_stateMember, cur);
                        if (st != null) _fpMember = OpenCameraMod.FindMember(st.GetType(), "FirstPerson");
                    }
                }
            }
            if (_fpMember == null) return;

            object holder = cur;
            if (_stateMember != null)
            {
                holder = OpenCameraMod.GetMemberValue(_stateMember, cur);
                if (holder == null) return;
            }
            var fpVal = OpenCameraMod.GetMemberValue(_fpMember, holder);
            if (!(fpVal is bool) || !(bool)fpVal) return;

            if ((DateTime.UtcNow - _lastOverview).TotalMilliseconds < 250) return;
            _lastOverview = DateTime.UtcNow;

            if (OpenCameraMod.RequestOverviewStatic != null)
            {
                OpenCameraMod.InvokeOverview(OpenCameraMod.RequestOverviewStatic, null);
            }
            else
            {
                var im = cur.GetType().GetMethods(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance)
                    .FirstOrDefault(m => m.Name == "RequestOverview" && m.GetParameters().All(p => p.IsOptional));
                if (im != null) OpenCameraMod.InvokeOverview(im, cur);
            }
        }
    }

    internal static class KeyGuard
    {
        private static int _tries;
        private static int _changed;
        private static bool _logged;
        private static readonly HashSet<object> _visited = new HashSet<object>();

        internal static void Enforce(object settings)
        {
            if (_changed > 0 || _tries > 60) return;
            _tries++;
            try
            {
                _visited.Clear();
                if (settings != null) Walk(settings, 0, null);
                if (OpenCameraMod.Rim3D != null)
                {
                    foreach (var t in OpenCameraMod.SafeTypes(OpenCameraMod.Rim3D))
                    {
                        foreach (var fi in t.GetFields(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
                        {
                            if (fi.FieldType != typeof(UnityEngine.KeyCode)) continue;
                            var n = Norm(fi.Name);
                            if (IsToggle(n)) { fi.SetValue(null, UnityEngine.KeyCode.O); _changed++; }
                        }
                    }
                }
                if (_changed > 0 && !_logged) { _logged = true; Log.Message(OpenCameraMod.Tag + "Toggle3D -> O (F8 zapasnoy), izmeneno: " + _changed); }
                else if (_tries == 60 && !_logged) { _logged = true; Log.Message(OpenCameraMod.Tag + "Toggle3D binding ne nayden — ostavlyayu F8."); }
            }
            catch (Exception e) { if (!_logged) { _logged = true; Log.Warning(OpenCameraMod.Tag + "key: " + e.Message); } }
        }

        private static string Norm(string s) { var sb = new System.Text.StringBuilder(); foreach (var c in s) if (char.IsLetterOrDigit(c)) sb.Append(char.ToLowerInvariant(c)); return sb.ToString(); }
        private static bool IsToggle(string n) { return n.Contains("toggle3d") || (n.Contains("toggle") && n.Contains("3d")); }

        private static void Walk(object o, int depth, string ctx)
        {
            if (o == null || depth > 3) return;
            if (o is string) return;
            var t = o.GetType();
            if (t.IsPrimitive || t.IsEnum) return;
            if (!_visited.Add(o)) return;

            var d = o as IDictionary;
            if (d != null)
            {
                foreach (DictionaryEntry e in d) Walk(e.Value, depth + 1, e.Key as string);
                return;
            }
            var en = o as IEnumerable;
            if (en != null)
            {
                foreach (var it in en) Walk(it, depth + 1, ctx);
                return;
            }

            const BindingFlags F = BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly;
            var ctxSb = new System.Text.StringBuilder(ctx ?? "");
            foreach (var fi in t.GetFields(F))
            {
                if (fi.FieldType != typeof(string)) continue;
                string s = null; try { s = fi.GetValue(o) as string; } catch { }
                if (s != null) ctxSb.Append(" ").Append(s);
            }
            string context = Norm(ctxSb.ToString());
            bool toggleCtx = IsToggle(context);

            foreach (var fi in t.GetFields(F))
            {
                if (fi.FieldType == typeof(UnityEngine.KeyCode))
                {
                    var n = Norm(fi.Name);
                    if (toggleCtx || IsToggle(n))
                    {
                        if (n.Contains("second") || n.Contains("alt") || n.Contains("backup") || n.EndsWith("2")) fi.SetValue(o, UnityEngine.KeyCode.F8);
                        else fi.SetValue(o, UnityEngine.KeyCode.O);
                        _changed++;
                    }
                }
                else if (!fi.FieldType.IsPrimitive && fi.FieldType != typeof(string) && !fi.FieldType.IsEnum)
                {
                    object v = null; try { v = fi.GetValue(o); } catch { }
                    Walk(v, depth + 1, ctx);
                }
            }
        }
    }

    internal static class SettingsGuard
    {
        private static object _settings;
        private static readonly List<KeyValuePair<FieldInfo, object>> _forced = new List<KeyValuePair<FieldInfo, object>>();
        private static bool _warned;
        internal static string Summary = "nastroyki ne naydeny";
        private static Type _msType;
        private static Type MsType { get { return _msType ?? (_msType = typeof(Mod).Assembly.GetType("Verse.ModSettings")); } }

        internal static void Enforce()
        {
            if (_settings == null) FindSettings();
            KeyGuard.Enforce(_settings);
            if (_settings == null) return;
            for (int i = 0; i < _forced.Count; i++)
            {
                var fi = _forced[i].Key;
                var val = _forced[i].Value;
                if (!Equals(fi.GetValue(_settings), val)) fi.SetValue(_settings, val);
            }
        }

        private static bool IsSettings(object v)
        {
            var ms = MsType;
            return v != null && ms != null && ms.IsInstanceOfType(v) && v.GetType().Assembly == OpenCameraMod.Rim3D;
        }

        private static object ScanType(Type t, object instance)
        {
            var ms = MsType; if (ms == null) return null;
            const BindingFlags F = BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly;
            for (Type cur = t; cur != null && cur != typeof(object); cur = cur.BaseType)
            {
                foreach (var fi in cur.GetFields(F))
                {
                    if (!ms.IsAssignableFrom(fi.FieldType)) continue;
                    object v = null; try { v = fi.GetValue(fi.IsStatic ? null : instance); } catch { }
                    if (IsSettings(v)) return v;
                }
                foreach (var pi in cur.GetProperties(F))
                {
                    if (!ms.IsAssignableFrom(pi.PropertyType) || pi.GetIndexParameters().Length > 0) continue;
                    var g = pi.GetGetMethod(true); if (g == null) continue;
                    object v = null; try { v = g.Invoke(g.IsStatic ? null : instance, null); } catch { }
                    if (IsSettings(v)) return v;
                }
            }
            return null;
        }

        private static object DeepSearch(object o, int depth)
        {
            if (o == null || depth > 4) return null;
            if (IsSettings(o)) return o;
            if (o is string) return null;
            var d = o as IDictionary;
            if (d != null)
            {
                foreach (DictionaryEntry e in d) { var r = DeepSearch(e.Value, depth + 1); if (r != null) return r; }
                return null;
            }
            var en = o as IEnumerable;
            if (en != null)
            {
                foreach (var it in en) { var r = DeepSearch(it, depth + 1); if (r != null) return r; }
                return null;
            }
            var t = o.GetType();
            if (t.Assembly == OpenCameraMod.Rim3D || t.Name.Contains("Settings") || t.Name.Contains("Pack"))
            {
                foreach (var fi in t.GetFields(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic))
                {
                    object v; try { v = fi.GetValue(o); } catch { continue; }
                    var r = DeepSearch(v, depth + 1); if (r != null) return r;
                }
            }
            return null;
        }

        private static void FindSettings()
        {
            if (OpenCameraMod.Rim3D == null) return;
            try
            {
                var f = typeof(LoadedModManager).GetField("runningMods", BindingFlags.Static | BindingFlags.NonPublic);
                var dict = f != null ? f.GetValue(null) as IDictionary : null;
                if (dict != null)
                {
                    foreach (DictionaryEntry e in dict)
                    {
                        var mod = e.Value as Mod;
                        if (mod == null || mod.GetType().Assembly != OpenCameraMod.Rim3D) continue;
                        _settings = ScanType(mod.GetType(), mod);
                        if (_settings != null) break;
                    }
                }
                if (_settings == null)
                {
                    foreach (var t in OpenCameraMod.SafeTypes(OpenCameraMod.Rim3D))
                    {
                        _settings = ScanType(t, null);
                        if (_settings != null) break;
                    }
                }
                if (_settings == null)
                {
                    foreach (var sf in typeof(LoadedModManager).GetFields(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
                    {
                        object v; try { v = sf.GetValue(null); } catch { continue; }
                        _settings = DeepSearch(v, 0);
                        if (_settings != null) break;
                    }
                }
                if (_settings == null)
                {
                    if (!_warned) { _warned = true; Log.Warning(OpenCameraMod.Tag + "ModSettings RimVision ne nayden."); }
                    return;
                }
                BuildForcedList();
            }
            catch (Exception e) { Log.Warning(OpenCameraMod.Tag + "settings: " + e.Message); }
        }

        private static string Normalize(string s)
        {
            var sb = new System.Text.StringBuilder(s.Length);
            foreach (var c in s) if (char.IsLetterOrDigit(c)) sb.Append(char.ToLowerInvariant(c));
            return sb.ToString();
        }

        private static object FalseValue(Type t)
        {
            if (t == typeof(bool)) return false;
            if (t.IsEnum) return Enum.ToObject(t, 0);
            if (t == typeof(int)) return 0;
            if (t == typeof(float)) return 0f;
            return null;
        }
        private static object TrueValue(Type t) { return t == typeof(bool) ? (object)true : null; }
        private static object ZeroValue(Type t)
        {
            if (t == typeof(int)) return 0;
            if (t == typeof(float)) return 0f;
            if (t == typeof(double)) return 0.0;
            if (t.IsEnum) return Enum.ToObject(t, 0);
            return null;
        }

        private static void BuildForcedList()
        {
            var all = new List<string>();
            foreach (var fi in _settings.GetType().GetFields(BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance))
            {
                all.Add(fi.Name + ":" + fi.FieldType.Name);
                var n = Normalize(fi.Name);
                object target;
                if (n.Contains("autogenerat") || (n.Contains("generat") && n.Contains("building"))) target = FalseValue(fi.FieldType);
                else if (n.Contains("animal") && n.Contains("plant")) target = FalseValue(fi.FieldType);
                else if (n.Contains("card") && n.Contains("distance")) target = ZeroValue(fi.FieldType);
                else if (n.Contains("card") && (n.Contains("model") || n.Contains("distant"))) target = TrueValue(fi.FieldType);
                else if (n.Contains("modellod") && !n.Contains("distance")) target = FalseValue(fi.FieldType);
                else continue;
                if (target != null) _forced.Add(new KeyValuePair<FieldInfo, object>(fi, target));
            }
            Summary = "forsirovano poley: " + _forced.Count + " (" + string.Join(", ", _forced.Select(kv => kv.Key.Name).ToArray()) + ")";
            Log.Message(OpenCameraMod.Tag + "polya nastroyek RimVision: " + string.Join(", ", all.ToArray()));
        }
    }
}