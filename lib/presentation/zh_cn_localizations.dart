import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Simplified Chinese [MaterialLocalizations] without extra intl dependencies.
class ZhCnMaterialLocalizations extends DefaultMaterialLocalizations {
  const ZhCnMaterialLocalizations();

  static const LocalizationsDelegate<MaterialLocalizations> delegate =
      _ZhCnMaterialLocalizationsDelegate();

  @override
  String get cutButtonLabel => '剪切';

  @override
  String get copyButtonLabel => '复制';

  @override
  String get pasteButtonLabel => '粘贴';

  @override
  String get selectAllButtonLabel => '全选';

  @override
  String get shareButtonLabel => '分享';

  @override
  String get lookUpButtonLabel => '查询';

  @override
  String get searchWebButtonLabel => '网页搜索';

  @override
  String get scanTextButtonLabel => '扫描文本';

  @override
  String get deleteButtonTooltip => '删除';

  @override
  String get moreButtonTooltip => '更多';

  @override
  String get backButtonTooltip => '返回';

  @override
  String get closeButtonTooltip => '关闭';

  @override
  String get closeButtonLabel => '关闭';

  @override
  String get cancelButtonLabel => '取消';

  @override
  String get okButtonLabel => '确定';

  @override
  String get continueButtonLabel => '继续';

  @override
  String get saveButtonLabel => '保存';

  @override
  String get showMenuTooltip => '显示菜单';

  @override
  String get clearButtonTooltip => '清除';

  @override
  String get searchFieldLabel => '搜索';

  @override
  String get dialogLabel => '对话框';

  @override
  String get alertDialogLabel => '提示';

  @override
  String get popupMenuLabel => '弹出菜单';

  @override
  String get menuDismissLabel => '关闭菜单';

  @override
  String get modalBarrierDismissLabel => '关闭';

  @override
  String get drawerLabel => '导航菜单';

  @override
  String get openAppDrawerTooltip => '打开导航菜单';
}

class _ZhCnMaterialLocalizationsDelegate
    extends LocalizationsDelegate<MaterialLocalizations> {
  const _ZhCnMaterialLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      SynchronousFuture<MaterialLocalizations>(
        const ZhCnMaterialLocalizations(),
      );

  @override
  bool shouldReload(_ZhCnMaterialLocalizationsDelegate old) => false;
}

/// Simplified Chinese [CupertinoLocalizations] for iOS/Cupertino menus and sheets.
class ZhCnCupertinoLocalizations extends DefaultCupertinoLocalizations {
  const ZhCnCupertinoLocalizations();

  static const LocalizationsDelegate<CupertinoLocalizations> delegate =
      _ZhCnCupertinoLocalizationsDelegate();

  @override
  String get cutButtonLabel => '剪切';

  @override
  String get copyButtonLabel => '复制';

  @override
  String get pasteButtonLabel => '粘贴';

  @override
  String get selectAllButtonLabel => '全选';

  @override
  String get shareButtonLabel => '分享';

  @override
  String get lookUpButtonLabel => '查询';

  @override
  String get searchWebButtonLabel => '网页搜索';

  @override
  String get clearButtonLabel => '清除';

  @override
  String get backButtonLabel => '返回';

  @override
  String get cancelButtonLabel => '取消';

  @override
  String get modalBarrierDismissLabel => '关闭';

  @override
  String get menuDismissLabel => '关闭菜单';

  @override
  String get searchTextFieldPlaceholderLabel => '搜索';

  @override
  String get alertDialogLabel => '提示';

  @override
  String get noSpellCheckReplacementsLabel => '未找到替换建议';
}

class _ZhCnCupertinoLocalizationsDelegate
    extends LocalizationsDelegate<CupertinoLocalizations> {
  const _ZhCnCupertinoLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture<CupertinoLocalizations>(
        const ZhCnCupertinoLocalizations(),
      );

  @override
  bool shouldReload(_ZhCnCupertinoLocalizationsDelegate old) => false;
}
