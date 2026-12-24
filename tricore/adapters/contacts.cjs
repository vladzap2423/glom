module.exports = function directory(d, a) {
  d.db.exec(
    "create table if not exists wa_names(a text,id text,name text,priority integer,primary key(a,id))",
  );
  const links = require("./senders.cjs")(d, "WhatsApp", a);
  const lookup = (id) =>
    d.all("select name,priority from wa_names where a=? and id=?", a, id)[0];
  function display(id) {
    return (
      lookup(id)?.name ||
      (/^\d+@s\.whatsapp\.net$/.test(id)
        ? "+" + id.split("@")[0]
        : id.endsWith("@g.us")
          ? "Группа · " + id.slice(-9, -5)
          : "Контакт · " + id.split("@")[0].slice(-6))
    );
  }
  function update(x) {
    const ids = [
      ...new Set(
        [x.id, x.lid, x.phoneNumber, x.pn].filter(
          (id) =>
            typeof id === "string" && /@(lid|s\.whatsapp\.net|g\.us)$/.test(id),
        ),
      ),
    ];
    let best = [x.name, x.verifiedName, x.notify, x.username]
      .map((name, i) => ({ name, priority: 5 - i }))
      .concat(ids.map(lookup))
      .filter((v) => v?.name?.trim() && !v.name.includes("@lid"))
      .sort((u, v) => v.priority - u.priority)[0];
    for (const id of ids) {
      if (best)
        d.run(
          "insert or replace into wa_names values(?,?,?,?)",
          a,
          id,
          best.name.trim(),
          best.priority,
        );
      else {
        let phone = ids.find((i) => /^\d+@s\.whatsapp\.net$/.test(i));
        if (phone)
          d.run(
            "insert or replace into wa_names values(?,?,?,1)",
            a,
            id,
            "+" + phone.split("@")[0],
          );
      }
      const title = display(id);
      if (lookup(id)) links.rename(id, title);
      d.run(
        "update chats set title=? where s='WhatsApp' and a=? and id=? and (title=id or title like 'Контакт · %' or title like 'Группа · %' or ?)",
        title,
        a,
        id,
        lookup(id) ? 1 : 0,
      );
    }
  }
  return { update, display, link: links.link, author: (id, fallback) => lookup(id)?.name || fallback || display(id) };
};
