// KiroshiNav Redscript bridge
// Reads tracked mappin metadata inside Redscript so CET Lua never receives
// strong ref<QuestMappin> / ref<IMappin> handles (whose GC delay prevents
// MappinsContainerController from despawning completed objective markers).

@if(ModuleExists("InWorldNavigation"))
public struct KiroshiNavMappinInfo {
  public let hasPin: Bool;
  public let variant: gamedataMappinVariant;
  public let widgetState: CName;
  public let posX: Float;
  public let posY: Float;
  public let posZ: Float;
}

@if(ModuleExists("InWorldNavigation"))
@addMethod(MinimapContainerController)
public func KiroshiNav_HasQuestMappin() -> Bool {
  let mappin: wref<QuestMappin> = this.GetQuestMappin();
  return IsDefined(mappin);
}

@if(ModuleExists("InWorldNavigation"))
@addMethod(MinimapContainerController)
public func KiroshiNav_HasPOIMappin() -> Bool {
  let mappin: wref<IMappin> = this.GetPOIMappin();
  return IsDefined(mappin);
}

@if(ModuleExists("InWorldNavigation"))
@addMethod(MinimapContainerController)
public func KiroshiNav_GetMappinInfo(isPoi: Bool) -> KiroshiNavMappinInfo {
  let info: KiroshiNavMappinInfo;
  let mappin: wref<IMappin>;
  if isPoi {
    mappin = this.GetPOIMappin();
  } else {
    mappin = this.GetQuestMappin();
  }
  if !IsDefined(mappin) {
    return info;
  }
  info.hasPin = true;
  let variant = mappin.GetVariant();
  info.variant = variant;
  let group = MappinUtils.GetMappinsGroup(variant);
  if IsDefined(group) {
    info.widgetState = group.WidgetState();
  }
  let pos = mappin.GetWorldPosition();
  info.posX = pos.X;
  info.posY = pos.Y;
  info.posZ = pos.Z;
  return info;
}
