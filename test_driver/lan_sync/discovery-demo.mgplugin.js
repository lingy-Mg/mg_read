/* @mgread-source-v1
{
  "id": "org.mgread.discovery-demo",
  "displayName": "发现组件演示",
  "description": "离线跨设备导入与书架关联测试",
  "version": "0.1.2",
  "pluginApi": 1,
  "contentKinds": ["novel"],
  "sourceUrl": "https://fixture.example/"
}
*/
// No requests are made while the receiving Runtime installs and activates this fixture.
export function activate() {}
export function discover() { return { kind: "document", document: { components: [] } }; }
export function search() { return { items: [], nextCursor: null, totalCount: 0 }; }
export function getDetail() { throw new Error("No online detail in the transfer fixture"); }
export function getChapters() { return { items: [] }; }
export function getContent() { throw new Error("No online chapter in the transfer fixture"); }
