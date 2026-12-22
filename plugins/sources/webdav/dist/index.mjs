import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);
var __create = Object.create;
var __defProp = Object.defineProperty;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __getProtoOf = Object.getPrototypeOf;
var __hasOwnProp = Object.prototype.hasOwnProperty;
var __commonJS = (cb, mod) => function __require() {
  try {
    return mod || (0, cb[__getOwnPropNames(cb)[0]])((mod = { exports: {} }).exports, mod), mod.exports;
  } catch (e) {
    throw mod = 0, e;
  }
};
var __copyProps = (to, from, except, desc) => {
  if (from && typeof from === "object" || typeof from === "function") {
    for (let key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(to, key) && key !== except)
        __defProp(to, key, { get: () => from[key], enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable });
  }
  return to;
};
var __toESM = (mod, isNodeMode, target) => (target = mod != null ? __create(__getProtoOf(mod)) : {}, __copyProps(
  // If the importer is in node compatibility mode or this is not an ESM
  // file that has been converted to a CommonJS file using a Babel-
  // compatible transform (i.e. "__esModule" has not been set), then set
  // "default" to the CommonJS "module.exports" for node compatibility.
  isNodeMode || !mod || !mod.__esModule ? __defProp(target, "default", { value: mod, enumerable: true }) : target,
  mod
));

// node_modules/xmlchars/xml/1.0/ed5.js
var require_ed5 = __commonJS({
  "node_modules/xmlchars/xml/1.0/ed5.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", { value: true });
    exports.CHAR = "	\n\r -퟿-�𐀀-􏿿";
    exports.S = " 	\r\n";
    exports.NAME_START_CHAR = ":A-Z_a-zÀ-ÖØ-öø-˿Ͱ-ͽͿ-῿‌‍⁰-↏Ⰰ-⿯、-퟿豈-﷏ﷰ-�𐀀-󯿿";
    exports.NAME_CHAR = "-" + exports.NAME_START_CHAR + ".0-9·̀-ͯ‿-⁀";
    exports.CHAR_RE = new RegExp("^[" + exports.CHAR + "]$", "u");
    exports.S_RE = new RegExp("^[" + exports.S + "]+$", "u");
    exports.NAME_START_CHAR_RE = new RegExp("^[" + exports.NAME_START_CHAR + "]$", "u");
    exports.NAME_CHAR_RE = new RegExp("^[" + exports.NAME_CHAR + "]$", "u");
    exports.NAME_RE = new RegExp("^[" + exports.NAME_START_CHAR + "][" + exports.NAME_CHAR + "]*$", "u");
    exports.NMTOKEN_RE = new RegExp("^[" + exports.NAME_CHAR + "]+$", "u");
    var TAB = 9;
    var NL = 10;
    var CR = 13;
    var SPACE = 32;
    exports.S_LIST = [SPACE, NL, CR, TAB];
    function isChar(c) {
      return c >= SPACE && c <= 55295 || c === NL || c === CR || c === TAB || c >= 57344 && c <= 65533 || c >= 65536 && c <= 1114111;
    }
    exports.isChar = isChar;
    function isS(c) {
      return c === SPACE || c === NL || c === CR || c === TAB;
    }
    exports.isS = isS;
    function isNameStartChar(c) {
      return c >= 65 && c <= 90 || c >= 97 && c <= 122 || c === 58 || c === 95 || c === 8204 || c === 8205 || c >= 192 && c <= 214 || c >= 216 && c <= 246 || c >= 248 && c <= 767 || c >= 880 && c <= 893 || c >= 895 && c <= 8191 || c >= 8304 && c <= 8591 || c >= 11264 && c <= 12271 || c >= 12289 && c <= 55295 || c >= 63744 && c <= 64975 || c >= 65008 && c <= 65533 || c >= 65536 && c <= 983039;
    }
    exports.isNameStartChar = isNameStartChar;
    function isNameChar(c) {
      return isNameStartChar(c) || c >= 48 && c <= 57 || c === 45 || c === 46 || c === 183 || c >= 768 && c <= 879 || c >= 8255 && c <= 8256;
    }
    exports.isNameChar = isNameChar;
  }
});

// node_modules/xmlchars/xml/1.1/ed2.js
var require_ed2 = __commonJS({
  "node_modules/xmlchars/xml/1.1/ed2.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", { value: true });
    exports.CHAR = "-퟿-�𐀀-􏿿";
    exports.RESTRICTED_CHAR = "-\b\v\f---";
    exports.S = " 	\r\n";
    exports.NAME_START_CHAR = ":A-Z_a-zÀ-ÖØ-öø-˿Ͱ-ͽͿ-῿‌‍⁰-↏Ⰰ-⿯、-퟿豈-﷏ﷰ-�𐀀-󯿿";
    exports.NAME_CHAR = "-" + exports.NAME_START_CHAR + ".0-9·̀-ͯ‿-⁀";
    exports.CHAR_RE = new RegExp("^[" + exports.CHAR + "]$", "u");
    exports.RESTRICTED_CHAR_RE = new RegExp("^[" + exports.RESTRICTED_CHAR + "]$", "u");
    exports.S_RE = new RegExp("^[" + exports.S + "]+$", "u");
    exports.NAME_START_CHAR_RE = new RegExp("^[" + exports.NAME_START_CHAR + "]$", "u");
    exports.NAME_CHAR_RE = new RegExp("^[" + exports.NAME_CHAR + "]$", "u");
    exports.NAME_RE = new RegExp("^[" + exports.NAME_START_CHAR + "][" + exports.NAME_CHAR + "]*$", "u");
    exports.NMTOKEN_RE = new RegExp("^[" + exports.NAME_CHAR + "]+$", "u");
    var TAB = 9;
    var NL = 10;
    var CR = 13;
    var SPACE = 32;
    exports.S_LIST = [SPACE, NL, CR, TAB];
    function isChar(c) {
      return c >= 1 && c <= 55295 || c >= 57344 && c <= 65533 || c >= 65536 && c <= 1114111;
    }
    exports.isChar = isChar;
    function isRestrictedChar(c) {
      return c >= 1 && c <= 8 || c === 11 || c === 12 || c >= 14 && c <= 31 || c >= 127 && c <= 132 || c >= 134 && c <= 159;
    }
    exports.isRestrictedChar = isRestrictedChar;
    function isCharAndNotRestricted(c) {
      return c === 9 || c === 10 || c === 13 || c > 31 && c < 127 || c === 133 || c > 159 && c <= 55295 || c >= 57344 && c <= 65533 || c >= 65536 && c <= 1114111;
    }
    exports.isCharAndNotRestricted = isCharAndNotRestricted;
    function isS(c) {
      return c === SPACE || c === NL || c === CR || c === TAB;
    }
    exports.isS = isS;
    function isNameStartChar(c) {
      return c >= 65 && c <= 90 || c >= 97 && c <= 122 || c === 58 || c === 95 || c === 8204 || c === 8205 || c >= 192 && c <= 214 || c >= 216 && c <= 246 || c >= 248 && c <= 767 || c >= 880 && c <= 893 || c >= 895 && c <= 8191 || c >= 8304 && c <= 8591 || c >= 11264 && c <= 12271 || c >= 12289 && c <= 55295 || c >= 63744 && c <= 64975 || c >= 65008 && c <= 65533 || c >= 65536 && c <= 983039;
    }
    exports.isNameStartChar = isNameStartChar;
    function isNameChar(c) {
      return isNameStartChar(c) || c >= 48 && c <= 57 || c === 45 || c === 46 || c === 183 || c >= 768 && c <= 879 || c >= 8255 && c <= 8256;
    }
    exports.isNameChar = isNameChar;
  }
});

// node_modules/xmlchars/xmlns/1.0/ed3.js
var require_ed3 = __commonJS({
  "node_modules/xmlchars/xmlns/1.0/ed3.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", { value: true });
    exports.NC_NAME_START_CHAR = "A-Z_a-zÀ-ÖØ-öø-˿Ͱ-ͽͿ-῿‌-‍⁰-↏Ⰰ-⿯、-퟿豈-﷏ﷰ-�𐀀-󯿿";
    exports.NC_NAME_CHAR = "-" + exports.NC_NAME_START_CHAR + ".0-9·̀-ͯ‿-⁀";
    exports.NC_NAME_START_CHAR_RE = new RegExp("^[" + exports.NC_NAME_START_CHAR + "]$", "u");
    exports.NC_NAME_CHAR_RE = new RegExp("^[" + exports.NC_NAME_CHAR + "]$", "u");
    exports.NC_NAME_RE = new RegExp("^[" + exports.NC_NAME_START_CHAR + "][" + exports.NC_NAME_CHAR + "]*$", "u");
    function isNCNameStartChar(c) {
      return c >= 65 && c <= 90 || c === 95 || c >= 97 && c <= 122 || c >= 192 && c <= 214 || c >= 216 && c <= 246 || c >= 248 && c <= 767 || c >= 880 && c <= 893 || c >= 895 && c <= 8191 || c >= 8204 && c <= 8205 || c >= 8304 && c <= 8591 || c >= 11264 && c <= 12271 || c >= 12289 && c <= 55295 || c >= 63744 && c <= 64975 || c >= 65008 && c <= 65533 || c >= 65536 && c <= 983039;
    }
    exports.isNCNameStartChar = isNCNameStartChar;
    function isNCNameChar(c) {
      return isNCNameStartChar(c) || (c === 45 || c === 46 || c >= 48 && c <= 57 || c === 183 || c >= 768 && c <= 879 || c >= 8255 && c <= 8256);
    }
    exports.isNCNameChar = isNCNameChar;
  }
});

// node_modules/saxes/saxes.js
var require_saxes = __commonJS({
  "node_modules/saxes/saxes.js"(exports) {
    "use strict";
    Object.defineProperty(exports, "__esModule", { value: true });
    exports.SaxesParser = exports.EVENTS = void 0;
    var ed5 = require_ed5();
    var ed2 = require_ed2();
    var NSed3 = require_ed3();
    var isS = ed5.isS;
    var isChar10 = ed5.isChar;
    var isNameStartChar = ed5.isNameStartChar;
    var isNameChar = ed5.isNameChar;
    var S_LIST = ed5.S_LIST;
    var NAME_RE = ed5.NAME_RE;
    var isChar11 = ed2.isChar;
    var isNCNameStartChar = NSed3.isNCNameStartChar;
    var isNCNameChar = NSed3.isNCNameChar;
    var NC_NAME_RE = NSed3.NC_NAME_RE;
    var XML_NAMESPACE = "http://www.w3.org/XML/1998/namespace";
    var XMLNS_NAMESPACE = "http://www.w3.org/2000/xmlns/";
    var rootNS = {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-assignment
      __proto__: null,
      xml: XML_NAMESPACE,
      xmlns: XMLNS_NAMESPACE
    };
    var XML_ENTITIES = {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-assignment
      __proto__: null,
      amp: "&",
      gt: ">",
      lt: "<",
      quot: '"',
      apos: "'"
    };
    var EOC = -1;
    var NL_LIKE = -2;
    var S_BEGIN = 0;
    var S_BEGIN_WHITESPACE = 1;
    var S_DOCTYPE = 2;
    var S_DOCTYPE_QUOTE = 3;
    var S_DTD = 4;
    var S_DTD_QUOTED = 5;
    var S_DTD_OPEN_WAKA = 6;
    var S_DTD_OPEN_WAKA_BANG = 7;
    var S_DTD_COMMENT = 8;
    var S_DTD_COMMENT_ENDING = 9;
    var S_DTD_COMMENT_ENDED = 10;
    var S_DTD_PI = 11;
    var S_DTD_PI_ENDING = 12;
    var S_TEXT = 13;
    var S_ENTITY = 14;
    var S_OPEN_WAKA = 15;
    var S_OPEN_WAKA_BANG = 16;
    var S_COMMENT = 17;
    var S_COMMENT_ENDING = 18;
    var S_COMMENT_ENDED = 19;
    var S_CDATA = 20;
    var S_CDATA_ENDING = 21;
    var S_CDATA_ENDING_2 = 22;
    var S_PI_FIRST_CHAR = 23;
    var S_PI_REST = 24;
    var S_PI_BODY = 25;
    var S_PI_ENDING = 26;
    var S_XML_DECL_NAME_START = 27;
    var S_XML_DECL_NAME = 28;
    var S_XML_DECL_EQ = 29;
    var S_XML_DECL_VALUE_START = 30;
    var S_XML_DECL_VALUE = 31;
    var S_XML_DECL_SEPARATOR = 32;
    var S_XML_DECL_ENDING = 33;
    var S_OPEN_TAG = 34;
    var S_OPEN_TAG_SLASH = 35;
    var S_ATTRIB = 36;
    var S_ATTRIB_NAME = 37;
    var S_ATTRIB_NAME_SAW_WHITE = 38;
    var S_ATTRIB_VALUE = 39;
    var S_ATTRIB_VALUE_QUOTED = 40;
    var S_ATTRIB_VALUE_CLOSED = 41;
    var S_ATTRIB_VALUE_UNQUOTED = 42;
    var S_CLOSE_TAG = 43;
    var S_CLOSE_TAG_SAW_WHITE = 44;
    var TAB = 9;
    var NL = 10;
    var CR = 13;
    var SPACE = 32;
    var BANG = 33;
    var DQUOTE = 34;
    var AMP = 38;
    var SQUOTE = 39;
    var MINUS = 45;
    var FORWARD_SLASH = 47;
    var SEMICOLON = 59;
    var LESS = 60;
    var EQUAL = 61;
    var GREATER = 62;
    var QUESTION = 63;
    var OPEN_BRACKET = 91;
    var CLOSE_BRACKET = 93;
    var NEL = 133;
    var LS = 8232;
    var isQuote = (c) => c === DQUOTE || c === SQUOTE;
    var QUOTES = [DQUOTE, SQUOTE];
    var DOCTYPE_TERMINATOR = [...QUOTES, OPEN_BRACKET, GREATER];
    var DTD_TERMINATOR = [...QUOTES, LESS, CLOSE_BRACKET];
    var XML_DECL_NAME_TERMINATOR = [EQUAL, QUESTION, ...S_LIST];
    var ATTRIB_VALUE_UNQUOTED_TERMINATOR = [...S_LIST, GREATER, AMP, LESS];
    function nsPairCheck(parser, prefix, uri) {
      switch (prefix) {
        case "xml":
          if (uri !== XML_NAMESPACE) {
            parser.fail(`xml prefix must be bound to ${XML_NAMESPACE}.`);
          }
          break;
        case "xmlns":
          if (uri !== XMLNS_NAMESPACE) {
            parser.fail(`xmlns prefix must be bound to ${XMLNS_NAMESPACE}.`);
          }
          break;
        default:
      }
      switch (uri) {
        case XMLNS_NAMESPACE:
          parser.fail(prefix === "" ? `the default namespace may not be set to ${uri}.` : `may not assign a prefix (even "xmlns") to the URI ${XMLNS_NAMESPACE}.`);
          break;
        case XML_NAMESPACE:
          switch (prefix) {
            case "xml":
              break;
            case "":
              parser.fail(`the default namespace may not be set to ${uri}.`);
              break;
            default:
              parser.fail("may not assign the xml namespace to another prefix.");
          }
          break;
        default:
      }
    }
    function nsMappingCheck(parser, mapping) {
      for (const local of Object.keys(mapping)) {
        nsPairCheck(parser, local, mapping[local]);
      }
    }
    var isNCName = (name) => NC_NAME_RE.test(name);
    var isName = (name) => NAME_RE.test(name);
    var FORBIDDEN_START = 0;
    var FORBIDDEN_BRACKET = 1;
    var FORBIDDEN_BRACKET_BRACKET = 2;
    exports.EVENTS = [
      "xmldecl",
      "text",
      "processinginstruction",
      "doctype",
      "comment",
      "opentagstart",
      "attribute",
      "opentag",
      "closetag",
      "cdata",
      "error",
      "end",
      "ready"
    ];
    var EVENT_NAME_TO_HANDLER_NAME = {
      xmldecl: "xmldeclHandler",
      text: "textHandler",
      processinginstruction: "piHandler",
      doctype: "doctypeHandler",
      comment: "commentHandler",
      opentagstart: "openTagStartHandler",
      attribute: "attributeHandler",
      opentag: "openTagHandler",
      closetag: "closeTagHandler",
      cdata: "cdataHandler",
      error: "errorHandler",
      end: "endHandler",
      ready: "readyHandler"
    };
    var SaxesParser2 = class {
      /**
       * @param opt The parser options.
       */
      constructor(opt) {
        this.opt = opt !== null && opt !== void 0 ? opt : {};
        this.fragmentOpt = !!this.opt.fragment;
        const xmlnsOpt = this.xmlnsOpt = !!this.opt.xmlns;
        this.trackPosition = this.opt.position !== false;
        this.fileName = this.opt.fileName;
        if (xmlnsOpt) {
          this.nameStartCheck = isNCNameStartChar;
          this.nameCheck = isNCNameChar;
          this.isName = isNCName;
          this.processAttribs = this.processAttribsNS;
          this.pushAttrib = this.pushAttribNS;
          this.ns = Object.assign({ __proto__: null }, rootNS);
          const additional = this.opt.additionalNamespaces;
          if (additional != null) {
            nsMappingCheck(this, additional);
            Object.assign(this.ns, additional);
          }
        } else {
          this.nameStartCheck = isNameStartChar;
          this.nameCheck = isNameChar;
          this.isName = isName;
          this.processAttribs = this.processAttribsPlain;
          this.pushAttrib = this.pushAttribPlain;
        }
        this.stateTable = [
          /* eslint-disable @typescript-eslint/unbound-method */
          this.sBegin,
          this.sBeginWhitespace,
          this.sDoctype,
          this.sDoctypeQuote,
          this.sDTD,
          this.sDTDQuoted,
          this.sDTDOpenWaka,
          this.sDTDOpenWakaBang,
          this.sDTDComment,
          this.sDTDCommentEnding,
          this.sDTDCommentEnded,
          this.sDTDPI,
          this.sDTDPIEnding,
          this.sText,
          this.sEntity,
          this.sOpenWaka,
          this.sOpenWakaBang,
          this.sComment,
          this.sCommentEnding,
          this.sCommentEnded,
          this.sCData,
          this.sCDataEnding,
          this.sCDataEnding2,
          this.sPIFirstChar,
          this.sPIRest,
          this.sPIBody,
          this.sPIEnding,
          this.sXMLDeclNameStart,
          this.sXMLDeclName,
          this.sXMLDeclEq,
          this.sXMLDeclValueStart,
          this.sXMLDeclValue,
          this.sXMLDeclSeparator,
          this.sXMLDeclEnding,
          this.sOpenTag,
          this.sOpenTagSlash,
          this.sAttrib,
          this.sAttribName,
          this.sAttribNameSawWhite,
          this.sAttribValue,
          this.sAttribValueQuoted,
          this.sAttribValueClosed,
          this.sAttribValueUnquoted,
          this.sCloseTag,
          this.sCloseTagSawWhite
          /* eslint-enable @typescript-eslint/unbound-method */
        ];
        this._init();
      }
      /**
       * Indicates whether or not the parser is closed. If ``true``, wait for
       * the ``ready`` event to write again.
       */
      get closed() {
        return this._closed;
      }
      _init() {
        var _a;
        this.openWakaBang = "";
        this.text = "";
        this.name = "";
        this.piTarget = "";
        this.entity = "";
        this.q = null;
        this.tags = [];
        this.tag = null;
        this.topNS = null;
        this.chunk = "";
        this.chunkPosition = 0;
        this.i = 0;
        this.prevI = 0;
        this.carriedFromPrevious = void 0;
        this.forbiddenState = FORBIDDEN_START;
        this.attribList = [];
        const { fragmentOpt } = this;
        this.state = fragmentOpt ? S_TEXT : S_BEGIN;
        this.reportedTextBeforeRoot = this.reportedTextAfterRoot = this.closedRoot = this.sawRoot = fragmentOpt;
        this.xmlDeclPossible = !fragmentOpt;
        this.xmlDeclExpects = ["version"];
        this.entityReturnState = void 0;
        let { defaultXMLVersion } = this.opt;
        if (defaultXMLVersion === void 0) {
          if (this.opt.forceXMLVersion === true) {
            throw new Error("forceXMLVersion set but defaultXMLVersion is not set");
          }
          defaultXMLVersion = "1.0";
        }
        this.setXMLVersion(defaultXMLVersion);
        this.positionAtNewLine = 0;
        this.doctype = false;
        this._closed = false;
        this.xmlDecl = {
          version: void 0,
          encoding: void 0,
          standalone: void 0
        };
        this.line = 1;
        this.column = 0;
        this.ENTITIES = Object.create(XML_ENTITIES);
        (_a = this.readyHandler) === null || _a === void 0 ? void 0 : _a.call(this);
      }
      /**
       * The stream position the parser is currently looking at. This field is
       * zero-based.
       *
       * This field is not based on counting Unicode characters but is to be
       * interpreted as a plain index into a JavaScript string.
       */
      get position() {
        return this.chunkPosition + this.i;
      }
      /**
       * The column number of the next character to be read by the parser.  *
       * This field is zero-based. (The first column in a line is 0.)
       *
       * This field reports the index at which the next character would be in the
       * line if the line were represented as a JavaScript string.  Note that this
       * *can* be different to a count based on the number of *Unicode characters*
       * due to how JavaScript handles astral plane characters.
       *
       * See [[column]] for a number that corresponds to a count of Unicode
       * characters.
       */
      get columnIndex() {
        return this.position - this.positionAtNewLine;
      }
      /**
       * Set an event listener on an event. The parser supports one handler per
       * event type. If you try to set an event handler over an existing handler,
       * the old handler is silently overwritten.
       *
       * @param name The event to listen to.
       *
       * @param handler The handler to set.
       */
      on(name, handler) {
        this[EVENT_NAME_TO_HANDLER_NAME[name]] = handler;
      }
      /**
       * Unset an event handler.
       *
       * @parma name The event to stop listening to.
       */
      off(name) {
        this[EVENT_NAME_TO_HANDLER_NAME[name]] = void 0;
      }
      /**
       * Make an error object. The error object will have a message that contains
       * the ``fileName`` option passed at the creation of the parser. If position
       * tracking was turned on, it will also have line and column number
       * information.
       *
       * @param message The message describing the error to report.
       *
       * @returns An error object with a properly formatted message.
       */
      makeError(message2) {
        var _a;
        let msg = (_a = this.fileName) !== null && _a !== void 0 ? _a : "";
        if (this.trackPosition) {
          if (msg.length > 0) {
            msg += ":";
          }
          msg += `${this.line}:${this.column}`;
        }
        if (msg.length > 0) {
          msg += ": ";
        }
        return new Error(msg + message2);
      }
      /**
       * Report a parsing error. This method is made public so that client code may
       * check for issues that are outside the scope of this project and can report
       * errors.
       *
       * @param message The error to report.
       *
       * @returns this
       */
      fail(message2) {
        const err = this.makeError(message2);
        const handler = this.errorHandler;
        if (handler === void 0) {
          throw err;
        } else {
          handler(err);
        }
        return this;
      }
      /**
       * Write a XML data to the parser.
       *
       * @param chunk The XML data to write.
       *
       * @returns this
       */
      // We do need object for the type here. Yes, it often causes problems
      // but not in this case.
      write(chunk) {
        if (this.closed) {
          return this.fail("cannot write after close; assign an onready handler.");
        }
        let end = false;
        if (chunk === null) {
          end = true;
          chunk = "";
        } else if (typeof chunk === "object") {
          chunk = chunk.toString();
        }
        if (this.carriedFromPrevious !== void 0) {
          chunk = `${this.carriedFromPrevious}${chunk}`;
          this.carriedFromPrevious = void 0;
        }
        let limit = chunk.length;
        const lastCode = chunk.charCodeAt(limit - 1);
        if (!end && // A trailing CR or surrogate must be carried over to the next
        // chunk.
        (lastCode === CR || lastCode >= 55296 && lastCode <= 56319)) {
          this.carriedFromPrevious = chunk[limit - 1];
          limit--;
          chunk = chunk.slice(0, limit);
        }
        const { stateTable } = this;
        this.chunk = chunk;
        this.i = 0;
        while (this.i < limit) {
          stateTable[this.state].call(this);
        }
        this.chunkPosition += limit;
        return end ? this.end() : this;
      }
      /**
       * Close the current stream. Perform final well-formedness checks and reset
       * the parser tstate.
       *
       * @returns this
       */
      close() {
        return this.write(null);
      }
      /**
       * Get a single code point out of the current chunk. This updates the current
       * position if we do position tracking.
       *
       * This is the algorithm to use for XML 1.0.
       *
       * @returns The character read.
       */
      getCode10() {
        const { chunk, i } = this;
        this.prevI = i;
        this.i = i + 1;
        if (i >= chunk.length) {
          return EOC;
        }
        const code = chunk.charCodeAt(i);
        this.column++;
        if (code < 55296) {
          if (code >= SPACE || code === TAB) {
            return code;
          }
          switch (code) {
            case NL:
              this.line++;
              this.column = 0;
              this.positionAtNewLine = this.position;
              return NL;
            case CR:
              if (chunk.charCodeAt(i + 1) === NL) {
                this.i = i + 2;
              }
              this.line++;
              this.column = 0;
              this.positionAtNewLine = this.position;
              return NL_LIKE;
            default:
              this.fail("disallowed character.");
              return code;
          }
        }
        if (code > 56319) {
          if (!(code >= 57344 && code <= 65533)) {
            this.fail("disallowed character.");
          }
          return code;
        }
        const final = 65536 + (code - 55296) * 1024 + (chunk.charCodeAt(i + 1) - 56320);
        this.i = i + 2;
        if (final > 1114111) {
          this.fail("disallowed character.");
        }
        return final;
      }
      /**
       * Get a single code point out of the current chunk. This updates the current
       * position if we do position tracking.
       *
       * This is the algorithm to use for XML 1.1.
       *
       * @returns {number} The character read.
       */
      getCode11() {
        const { chunk, i } = this;
        this.prevI = i;
        this.i = i + 1;
        if (i >= chunk.length) {
          return EOC;
        }
        const code = chunk.charCodeAt(i);
        this.column++;
        if (code < 55296) {
          if (code > 31 && code < 127 || code > 159 && code !== LS || code === TAB) {
            return code;
          }
          switch (code) {
            case NL:
              this.line++;
              this.column = 0;
              this.positionAtNewLine = this.position;
              return NL;
            case CR: {
              const next = chunk.charCodeAt(i + 1);
              if (next === NL || next === NEL) {
                this.i = i + 2;
              }
            }
            /* yes, fall through */
            case NEL:
            // 0x85
            case LS:
              this.line++;
              this.column = 0;
              this.positionAtNewLine = this.position;
              return NL_LIKE;
            default:
              this.fail("disallowed character.");
              return code;
          }
        }
        if (code > 56319) {
          if (!(code >= 57344 && code <= 65533)) {
            this.fail("disallowed character.");
          }
          return code;
        }
        const final = 65536 + (code - 55296) * 1024 + (chunk.charCodeAt(i + 1) - 56320);
        this.i = i + 2;
        if (final > 1114111) {
          this.fail("disallowed character.");
        }
        return final;
      }
      /**
       * Like ``getCode`` but with the return value normalized so that ``NL`` is
       * returned for ``NL_LIKE``.
       */
      getCodeNorm() {
        const c = this.getCode();
        return c === NL_LIKE ? NL : c;
      }
      unget() {
        this.i = this.prevI;
        this.column--;
      }
      /**
       * Capture characters into a buffer until encountering one of a set of
       * characters.
       *
       * @param chars An array of codepoints. Encountering a character in the array
       * ends the capture. (``chars`` may safely contain ``NL``.)
       *
       * @return The character code that made the capture end, or ``EOC`` if we hit
       * the end of the chunk. The return value cannot be NL_LIKE: NL is returned
       * instead.
       */
      captureTo(chars) {
        let { i: start } = this;
        const { chunk } = this;
        while (true) {
          const c = this.getCode();
          const isNLLike = c === NL_LIKE;
          const final = isNLLike ? NL : c;
          if (final === EOC || chars.includes(final)) {
            this.text += chunk.slice(start, this.prevI);
            return final;
          }
          if (isNLLike) {
            this.text += `${chunk.slice(start, this.prevI)}
`;
            start = this.i;
          }
        }
      }
      /**
       * Capture characters into a buffer until encountering a character.
       *
       * @param char The codepoint that ends the capture. **NOTE ``char`` MAY NOT
       * CONTAIN ``NL``.** Passing ``NL`` will result in buggy behavior.
       *
       * @return ``true`` if we ran into the character. Otherwise, we ran into the
       * end of the current chunk.
       */
      captureToChar(char) {
        let { i: start } = this;
        const { chunk } = this;
        while (true) {
          let c = this.getCode();
          switch (c) {
            case NL_LIKE:
              this.text += `${chunk.slice(start, this.prevI)}
`;
              start = this.i;
              c = NL;
              break;
            case EOC:
              this.text += chunk.slice(start);
              return false;
            default:
          }
          if (c === char) {
            this.text += chunk.slice(start, this.prevI);
            return true;
          }
        }
      }
      /**
       * Capture characters that satisfy ``isNameChar`` into the ``name`` field of
       * this parser.
       *
       * @return The character code that made the test fail, or ``EOC`` if we hit
       * the end of the chunk. The return value cannot be NL_LIKE: NL is returned
       * instead.
       */
      captureNameChars() {
        const { chunk, i: start } = this;
        while (true) {
          const c = this.getCode();
          if (c === EOC) {
            this.name += chunk.slice(start);
            return EOC;
          }
          if (!isNameChar(c)) {
            this.name += chunk.slice(start, this.prevI);
            return c === NL_LIKE ? NL : c;
          }
        }
      }
      /**
       * Skip white spaces.
       *
       * @return The character that ended the skip, or ``EOC`` if we hit
       * the end of the chunk. The return value cannot be NL_LIKE: NL is returned
       * instead.
       */
      skipSpaces() {
        while (true) {
          const c = this.getCodeNorm();
          if (c === EOC || !isS(c)) {
            return c;
          }
        }
      }
      setXMLVersion(version) {
        this.currentXMLVersion = version;
        if (version === "1.0") {
          this.isChar = isChar10;
          this.getCode = this.getCode10;
        } else {
          this.isChar = isChar11;
          this.getCode = this.getCode11;
        }
      }
      // STATE ENGINE METHODS
      // This needs to be a state separate from S_BEGIN_WHITESPACE because we want
      // to be sure never to come back to this state later.
      sBegin() {
        if (this.chunk.charCodeAt(0) === 65279) {
          this.i++;
          this.column++;
        }
        this.state = S_BEGIN_WHITESPACE;
      }
      sBeginWhitespace() {
        const iBefore = this.i;
        const c = this.skipSpaces();
        if (this.prevI !== iBefore) {
          this.xmlDeclPossible = false;
        }
        switch (c) {
          case LESS:
            this.state = S_OPEN_WAKA;
            if (this.text.length !== 0) {
              throw new Error("no-empty text at start");
            }
            break;
          case EOC:
            break;
          default:
            this.unget();
            this.state = S_TEXT;
            this.xmlDeclPossible = false;
        }
      }
      sDoctype() {
        var _a;
        const c = this.captureTo(DOCTYPE_TERMINATOR);
        switch (c) {
          case GREATER: {
            (_a = this.doctypeHandler) === null || _a === void 0 ? void 0 : _a.call(this, this.text);
            this.text = "";
            this.state = S_TEXT;
            this.doctype = true;
            break;
          }
          case EOC:
            break;
          default:
            this.text += String.fromCodePoint(c);
            if (c === OPEN_BRACKET) {
              this.state = S_DTD;
            } else if (isQuote(c)) {
              this.state = S_DOCTYPE_QUOTE;
              this.q = c;
            }
        }
      }
      sDoctypeQuote() {
        const q = this.q;
        if (this.captureToChar(q)) {
          this.text += String.fromCodePoint(q);
          this.q = null;
          this.state = S_DOCTYPE;
        }
      }
      sDTD() {
        const c = this.captureTo(DTD_TERMINATOR);
        if (c === EOC) {
          return;
        }
        this.text += String.fromCodePoint(c);
        if (c === CLOSE_BRACKET) {
          this.state = S_DOCTYPE;
        } else if (c === LESS) {
          this.state = S_DTD_OPEN_WAKA;
        } else if (isQuote(c)) {
          this.state = S_DTD_QUOTED;
          this.q = c;
        }
      }
      sDTDQuoted() {
        const q = this.q;
        if (this.captureToChar(q)) {
          this.text += String.fromCodePoint(q);
          this.state = S_DTD;
          this.q = null;
        }
      }
      sDTDOpenWaka() {
        const c = this.getCodeNorm();
        this.text += String.fromCodePoint(c);
        switch (c) {
          case BANG:
            this.state = S_DTD_OPEN_WAKA_BANG;
            this.openWakaBang = "";
            break;
          case QUESTION:
            this.state = S_DTD_PI;
            break;
          default:
            this.state = S_DTD;
        }
      }
      sDTDOpenWakaBang() {
        const char = String.fromCodePoint(this.getCodeNorm());
        const owb = this.openWakaBang += char;
        this.text += char;
        if (owb !== "-") {
          this.state = owb === "--" ? S_DTD_COMMENT : S_DTD;
          this.openWakaBang = "";
        }
      }
      sDTDComment() {
        if (this.captureToChar(MINUS)) {
          this.text += "-";
          this.state = S_DTD_COMMENT_ENDING;
        }
      }
      sDTDCommentEnding() {
        const c = this.getCodeNorm();
        this.text += String.fromCodePoint(c);
        this.state = c === MINUS ? S_DTD_COMMENT_ENDED : S_DTD_COMMENT;
      }
      sDTDCommentEnded() {
        const c = this.getCodeNorm();
        this.text += String.fromCodePoint(c);
        if (c === GREATER) {
          this.state = S_DTD;
        } else {
          this.fail("malformed comment.");
          this.state = S_DTD_COMMENT;
        }
      }
      sDTDPI() {
        if (this.captureToChar(QUESTION)) {
          this.text += "?";
          this.state = S_DTD_PI_ENDING;
        }
      }
      sDTDPIEnding() {
        const c = this.getCodeNorm();
        this.text += String.fromCodePoint(c);
        if (c === GREATER) {
          this.state = S_DTD;
        }
      }
      sText() {
        if (this.tags.length !== 0) {
          this.handleTextInRoot();
        } else {
          this.handleTextOutsideRoot();
        }
      }
      sEntity() {
        let { i: start } = this;
        const { chunk } = this;
        loop:
          while (true) {
            switch (this.getCode()) {
              case NL_LIKE:
                this.entity += `${chunk.slice(start, this.prevI)}
`;
                start = this.i;
                break;
              case SEMICOLON: {
                const { entityReturnState } = this;
                const entity = this.entity + chunk.slice(start, this.prevI);
                this.state = entityReturnState;
                let parsed;
                if (entity === "") {
                  this.fail("empty entity name.");
                  parsed = "&;";
                } else {
                  parsed = this.parseEntity(entity);
                  this.entity = "";
                }
                if (entityReturnState !== S_TEXT || this.textHandler !== void 0) {
                  this.text += parsed;
                }
                break loop;
              }
              case EOC:
                this.entity += chunk.slice(start);
                break loop;
              default:
            }
          }
      }
      sOpenWaka() {
        const c = this.getCode();
        if (isNameStartChar(c)) {
          this.state = S_OPEN_TAG;
          this.unget();
          this.xmlDeclPossible = false;
        } else {
          switch (c) {
            case FORWARD_SLASH:
              this.state = S_CLOSE_TAG;
              this.xmlDeclPossible = false;
              break;
            case BANG:
              this.state = S_OPEN_WAKA_BANG;
              this.openWakaBang = "";
              this.xmlDeclPossible = false;
              break;
            case QUESTION:
              this.state = S_PI_FIRST_CHAR;
              break;
            default:
              this.fail("disallowed character in tag name");
              this.state = S_TEXT;
              this.xmlDeclPossible = false;
          }
        }
      }
      sOpenWakaBang() {
        this.openWakaBang += String.fromCodePoint(this.getCodeNorm());
        switch (this.openWakaBang) {
          case "[CDATA[":
            if (!this.sawRoot && !this.reportedTextBeforeRoot) {
              this.fail("text data outside of root node.");
              this.reportedTextBeforeRoot = true;
            }
            if (this.closedRoot && !this.reportedTextAfterRoot) {
              this.fail("text data outside of root node.");
              this.reportedTextAfterRoot = true;
            }
            this.state = S_CDATA;
            this.openWakaBang = "";
            break;
          case "--":
            this.state = S_COMMENT;
            this.openWakaBang = "";
            break;
          case "DOCTYPE":
            this.state = S_DOCTYPE;
            if (this.doctype || this.sawRoot) {
              this.fail("inappropriately located doctype declaration.");
            }
            this.openWakaBang = "";
            break;
          default:
            if (this.openWakaBang.length >= 7) {
              this.fail("incorrect syntax.");
            }
        }
      }
      sComment() {
        if (this.captureToChar(MINUS)) {
          this.state = S_COMMENT_ENDING;
        }
      }
      sCommentEnding() {
        var _a;
        const c = this.getCodeNorm();
        if (c === MINUS) {
          this.state = S_COMMENT_ENDED;
          (_a = this.commentHandler) === null || _a === void 0 ? void 0 : _a.call(this, this.text);
          this.text = "";
        } else {
          this.text += `-${String.fromCodePoint(c)}`;
          this.state = S_COMMENT;
        }
      }
      sCommentEnded() {
        const c = this.getCodeNorm();
        if (c !== GREATER) {
          this.fail("malformed comment.");
          this.text += `--${String.fromCodePoint(c)}`;
          this.state = S_COMMENT;
        } else {
          this.state = S_TEXT;
        }
      }
      sCData() {
        if (this.captureToChar(CLOSE_BRACKET)) {
          this.state = S_CDATA_ENDING;
        }
      }
      sCDataEnding() {
        const c = this.getCodeNorm();
        if (c === CLOSE_BRACKET) {
          this.state = S_CDATA_ENDING_2;
        } else {
          this.text += `]${String.fromCodePoint(c)}`;
          this.state = S_CDATA;
        }
      }
      sCDataEnding2() {
        var _a;
        const c = this.getCodeNorm();
        switch (c) {
          case GREATER: {
            (_a = this.cdataHandler) === null || _a === void 0 ? void 0 : _a.call(this, this.text);
            this.text = "";
            this.state = S_TEXT;
            break;
          }
          case CLOSE_BRACKET:
            this.text += "]";
            break;
          default:
            this.text += `]]${String.fromCodePoint(c)}`;
            this.state = S_CDATA;
        }
      }
      // We need this separate state to check the first character fo the pi target
      // with this.nameStartCheck which allows less characters than this.nameCheck.
      sPIFirstChar() {
        const c = this.getCodeNorm();
        if (this.nameStartCheck(c)) {
          this.piTarget += String.fromCodePoint(c);
          this.state = S_PI_REST;
        } else if (c === QUESTION || isS(c)) {
          this.fail("processing instruction without a target.");
          this.state = c === QUESTION ? S_PI_ENDING : S_PI_BODY;
        } else {
          this.fail("disallowed character in processing instruction name.");
          this.piTarget += String.fromCodePoint(c);
          this.state = S_PI_REST;
        }
      }
      sPIRest() {
        const { chunk, i: start } = this;
        while (true) {
          const c = this.getCodeNorm();
          if (c === EOC) {
            this.piTarget += chunk.slice(start);
            return;
          }
          if (!this.nameCheck(c)) {
            this.piTarget += chunk.slice(start, this.prevI);
            const isQuestion = c === QUESTION;
            if (isQuestion || isS(c)) {
              if (this.piTarget === "xml") {
                if (!this.xmlDeclPossible) {
                  this.fail("an XML declaration must be at the start of the document.");
                }
                this.state = isQuestion ? S_XML_DECL_ENDING : S_XML_DECL_NAME_START;
              } else {
                this.state = isQuestion ? S_PI_ENDING : S_PI_BODY;
              }
            } else {
              this.fail("disallowed character in processing instruction name.");
              this.piTarget += String.fromCodePoint(c);
            }
            break;
          }
        }
      }
      sPIBody() {
        if (this.text.length === 0) {
          const c = this.getCodeNorm();
          if (c === QUESTION) {
            this.state = S_PI_ENDING;
          } else if (!isS(c)) {
            this.text = String.fromCodePoint(c);
          }
        } else if (this.captureToChar(QUESTION)) {
          this.state = S_PI_ENDING;
        }
      }
      sPIEnding() {
        var _a;
        const c = this.getCodeNorm();
        if (c === GREATER) {
          const { piTarget } = this;
          if (piTarget.toLowerCase() === "xml") {
            this.fail("the XML declaration must appear at the start of the document.");
          }
          (_a = this.piHandler) === null || _a === void 0 ? void 0 : _a.call(this, {
            target: piTarget,
            body: this.text
          });
          this.piTarget = this.text = "";
          this.state = S_TEXT;
        } else if (c === QUESTION) {
          this.text += "?";
        } else {
          this.text += `?${String.fromCodePoint(c)}`;
          this.state = S_PI_BODY;
        }
        this.xmlDeclPossible = false;
      }
      sXMLDeclNameStart() {
        const c = this.skipSpaces();
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          return;
        }
        if (c !== EOC) {
          this.state = S_XML_DECL_NAME;
          this.name = String.fromCodePoint(c);
        }
      }
      sXMLDeclName() {
        const c = this.captureTo(XML_DECL_NAME_TERMINATOR);
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          this.name += this.text;
          this.text = "";
          this.fail("XML declaration is incomplete.");
          return;
        }
        if (!(isS(c) || c === EQUAL)) {
          return;
        }
        this.name += this.text;
        this.text = "";
        if (!this.xmlDeclExpects.includes(this.name)) {
          switch (this.name.length) {
            case 0:
              this.fail("did not expect any more name/value pairs.");
              break;
            case 1:
              this.fail(`expected the name ${this.xmlDeclExpects[0]}.`);
              break;
            default:
              this.fail(`expected one of ${this.xmlDeclExpects.join(", ")}`);
          }
        }
        this.state = c === EQUAL ? S_XML_DECL_VALUE_START : S_XML_DECL_EQ;
      }
      sXMLDeclEq() {
        const c = this.getCodeNorm();
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          this.fail("XML declaration is incomplete.");
          return;
        }
        if (isS(c)) {
          return;
        }
        if (c !== EQUAL) {
          this.fail("value required.");
        }
        this.state = S_XML_DECL_VALUE_START;
      }
      sXMLDeclValueStart() {
        const c = this.getCodeNorm();
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          this.fail("XML declaration is incomplete.");
          return;
        }
        if (isS(c)) {
          return;
        }
        if (!isQuote(c)) {
          this.fail("value must be quoted.");
          this.q = SPACE;
        } else {
          this.q = c;
        }
        this.state = S_XML_DECL_VALUE;
      }
      sXMLDeclValue() {
        const c = this.captureTo([this.q, QUESTION]);
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          this.text = "";
          this.fail("XML declaration is incomplete.");
          return;
        }
        if (c === EOC) {
          return;
        }
        const value = this.text;
        this.text = "";
        switch (this.name) {
          case "version": {
            this.xmlDeclExpects = ["encoding", "standalone"];
            const version = value;
            this.xmlDecl.version = version;
            if (!/^1\.[0-9]+$/.test(version)) {
              this.fail("version number must match /^1\\.[0-9]+$/.");
            } else if (!this.opt.forceXMLVersion) {
              this.setXMLVersion(version);
            }
            break;
          }
          case "encoding":
            if (!/^[A-Za-z][A-Za-z0-9._-]*$/.test(value)) {
              this.fail("encoding value must match /^[A-Za-z0-9][A-Za-z0-9._-]*$/.");
            }
            this.xmlDeclExpects = ["standalone"];
            this.xmlDecl.encoding = value;
            break;
          case "standalone":
            if (value !== "yes" && value !== "no") {
              this.fail('standalone value must match "yes" or "no".');
            }
            this.xmlDeclExpects = [];
            this.xmlDecl.standalone = value;
            break;
          default:
        }
        this.name = "";
        this.state = S_XML_DECL_SEPARATOR;
      }
      sXMLDeclSeparator() {
        const c = this.getCodeNorm();
        if (c === QUESTION) {
          this.state = S_XML_DECL_ENDING;
          return;
        }
        if (!isS(c)) {
          this.fail("whitespace required.");
          this.unget();
        }
        this.state = S_XML_DECL_NAME_START;
      }
      sXMLDeclEnding() {
        var _a;
        const c = this.getCodeNorm();
        if (c === GREATER) {
          if (this.piTarget !== "xml") {
            this.fail("processing instructions are not allowed before root.");
          } else if (this.name !== "version" && this.xmlDeclExpects.includes("version")) {
            this.fail("XML declaration must contain a version.");
          }
          (_a = this.xmldeclHandler) === null || _a === void 0 ? void 0 : _a.call(this, this.xmlDecl);
          this.name = "";
          this.piTarget = this.text = "";
          this.state = S_TEXT;
        } else {
          this.fail("The character ? is disallowed anywhere in XML declarations.");
        }
        this.xmlDeclPossible = false;
      }
      sOpenTag() {
        var _a;
        const c = this.captureNameChars();
        if (c === EOC) {
          return;
        }
        const tag = this.tag = {
          name: this.name,
          attributes: /* @__PURE__ */ Object.create(null)
        };
        this.name = "";
        if (this.xmlnsOpt) {
          this.topNS = tag.ns = /* @__PURE__ */ Object.create(null);
        }
        (_a = this.openTagStartHandler) === null || _a === void 0 ? void 0 : _a.call(this, tag);
        this.sawRoot = true;
        if (!this.fragmentOpt && this.closedRoot) {
          this.fail("documents may contain only one root.");
        }
        switch (c) {
          case GREATER:
            this.openTag();
            break;
          case FORWARD_SLASH:
            this.state = S_OPEN_TAG_SLASH;
            break;
          default:
            if (!isS(c)) {
              this.fail("disallowed character in tag name.");
            }
            this.state = S_ATTRIB;
        }
      }
      sOpenTagSlash() {
        if (this.getCode() === GREATER) {
          this.openSelfClosingTag();
        } else {
          this.fail("forward-slash in opening tag not followed by >.");
          this.state = S_ATTRIB;
        }
      }
      sAttrib() {
        const c = this.skipSpaces();
        if (c === EOC) {
          return;
        }
        if (isNameStartChar(c)) {
          this.unget();
          this.state = S_ATTRIB_NAME;
        } else if (c === GREATER) {
          this.openTag();
        } else if (c === FORWARD_SLASH) {
          this.state = S_OPEN_TAG_SLASH;
        } else {
          this.fail("disallowed character in attribute name.");
        }
      }
      sAttribName() {
        const c = this.captureNameChars();
        if (c === EQUAL) {
          this.state = S_ATTRIB_VALUE;
        } else if (isS(c)) {
          this.state = S_ATTRIB_NAME_SAW_WHITE;
        } else if (c === GREATER) {
          this.fail("attribute without value.");
          this.pushAttrib(this.name, this.name);
          this.name = this.text = "";
          this.openTag();
        } else if (c !== EOC) {
          this.fail("disallowed character in attribute name.");
        }
      }
      sAttribNameSawWhite() {
        const c = this.skipSpaces();
        switch (c) {
          case EOC:
            return;
          case EQUAL:
            this.state = S_ATTRIB_VALUE;
            break;
          default:
            this.fail("attribute without value.");
            this.text = "";
            this.name = "";
            if (c === GREATER) {
              this.openTag();
            } else if (isNameStartChar(c)) {
              this.unget();
              this.state = S_ATTRIB_NAME;
            } else {
              this.fail("disallowed character in attribute name.");
              this.state = S_ATTRIB;
            }
        }
      }
      sAttribValue() {
        const c = this.getCodeNorm();
        if (isQuote(c)) {
          this.q = c;
          this.state = S_ATTRIB_VALUE_QUOTED;
        } else if (!isS(c)) {
          this.fail("unquoted attribute value.");
          this.state = S_ATTRIB_VALUE_UNQUOTED;
          this.unget();
        }
      }
      sAttribValueQuoted() {
        const { q, chunk } = this;
        let { i: start } = this;
        while (true) {
          switch (this.getCode()) {
            case q:
              this.pushAttrib(this.name, this.text + chunk.slice(start, this.prevI));
              this.name = this.text = "";
              this.q = null;
              this.state = S_ATTRIB_VALUE_CLOSED;
              return;
            case AMP:
              this.text += chunk.slice(start, this.prevI);
              this.state = S_ENTITY;
              this.entityReturnState = S_ATTRIB_VALUE_QUOTED;
              return;
            case NL:
            case NL_LIKE:
            case TAB:
              this.text += `${chunk.slice(start, this.prevI)} `;
              start = this.i;
              break;
            case LESS:
              this.text += chunk.slice(start, this.prevI);
              this.fail("disallowed character.");
              return;
            case EOC:
              this.text += chunk.slice(start);
              return;
            default:
          }
        }
      }
      sAttribValueClosed() {
        const c = this.getCodeNorm();
        if (isS(c)) {
          this.state = S_ATTRIB;
        } else if (c === GREATER) {
          this.openTag();
        } else if (c === FORWARD_SLASH) {
          this.state = S_OPEN_TAG_SLASH;
        } else if (isNameStartChar(c)) {
          this.fail("no whitespace between attributes.");
          this.unget();
          this.state = S_ATTRIB_NAME;
        } else {
          this.fail("disallowed character in attribute name.");
        }
      }
      sAttribValueUnquoted() {
        const c = this.captureTo(ATTRIB_VALUE_UNQUOTED_TERMINATOR);
        switch (c) {
          case AMP:
            this.state = S_ENTITY;
            this.entityReturnState = S_ATTRIB_VALUE_UNQUOTED;
            break;
          case LESS:
            this.fail("disallowed character.");
            break;
          case EOC:
            break;
          default:
            if (this.text.includes("]]>")) {
              this.fail('the string "]]>" is disallowed in char data.');
            }
            this.pushAttrib(this.name, this.text);
            this.name = this.text = "";
            if (c === GREATER) {
              this.openTag();
            } else {
              this.state = S_ATTRIB;
            }
        }
      }
      sCloseTag() {
        const c = this.captureNameChars();
        if (c === GREATER) {
          this.closeTag();
        } else if (isS(c)) {
          this.state = S_CLOSE_TAG_SAW_WHITE;
        } else if (c !== EOC) {
          this.fail("disallowed character in closing tag.");
        }
      }
      sCloseTagSawWhite() {
        switch (this.skipSpaces()) {
          case GREATER:
            this.closeTag();
            break;
          case EOC:
            break;
          default:
            this.fail("disallowed character in closing tag.");
        }
      }
      // END OF STATE ENGINE METHODS
      handleTextInRoot() {
        let { i: start, forbiddenState } = this;
        const { chunk, textHandler: handler } = this;
        scanLoop:
          while (true) {
            switch (this.getCode()) {
              case LESS: {
                this.state = S_OPEN_WAKA;
                if (handler !== void 0) {
                  const { text } = this;
                  const slice = chunk.slice(start, this.prevI);
                  if (text.length !== 0) {
                    handler(text + slice);
                    this.text = "";
                  } else if (slice.length !== 0) {
                    handler(slice);
                  }
                }
                forbiddenState = FORBIDDEN_START;
                break scanLoop;
              }
              case AMP:
                this.state = S_ENTITY;
                this.entityReturnState = S_TEXT;
                if (handler !== void 0) {
                  this.text += chunk.slice(start, this.prevI);
                }
                forbiddenState = FORBIDDEN_START;
                break scanLoop;
              case CLOSE_BRACKET:
                switch (forbiddenState) {
                  case FORBIDDEN_START:
                    forbiddenState = FORBIDDEN_BRACKET;
                    break;
                  case FORBIDDEN_BRACKET:
                    forbiddenState = FORBIDDEN_BRACKET_BRACKET;
                    break;
                  case FORBIDDEN_BRACKET_BRACKET:
                    break;
                  default:
                    throw new Error("impossible state");
                }
                break;
              case GREATER:
                if (forbiddenState === FORBIDDEN_BRACKET_BRACKET) {
                  this.fail('the string "]]>" is disallowed in char data.');
                }
                forbiddenState = FORBIDDEN_START;
                break;
              case NL_LIKE:
                if (handler !== void 0) {
                  this.text += `${chunk.slice(start, this.prevI)}
`;
                }
                start = this.i;
                forbiddenState = FORBIDDEN_START;
                break;
              case EOC:
                if (handler !== void 0) {
                  this.text += chunk.slice(start);
                }
                break scanLoop;
              default:
                forbiddenState = FORBIDDEN_START;
            }
          }
        this.forbiddenState = forbiddenState;
      }
      handleTextOutsideRoot() {
        let { i: start } = this;
        const { chunk, textHandler: handler } = this;
        let nonSpace = false;
        outRootLoop:
          while (true) {
            const code = this.getCode();
            switch (code) {
              case LESS: {
                this.state = S_OPEN_WAKA;
                if (handler !== void 0) {
                  const { text } = this;
                  const slice = chunk.slice(start, this.prevI);
                  if (text.length !== 0) {
                    handler(text + slice);
                    this.text = "";
                  } else if (slice.length !== 0) {
                    handler(slice);
                  }
                }
                break outRootLoop;
              }
              case AMP:
                this.state = S_ENTITY;
                this.entityReturnState = S_TEXT;
                if (handler !== void 0) {
                  this.text += chunk.slice(start, this.prevI);
                }
                nonSpace = true;
                break outRootLoop;
              case NL_LIKE:
                if (handler !== void 0) {
                  this.text += `${chunk.slice(start, this.prevI)}
`;
                }
                start = this.i;
                break;
              case EOC:
                if (handler !== void 0) {
                  this.text += chunk.slice(start);
                }
                break outRootLoop;
              default:
                if (!isS(code)) {
                  nonSpace = true;
                }
            }
          }
        if (!nonSpace) {
          return;
        }
        if (!this.sawRoot && !this.reportedTextBeforeRoot) {
          this.fail("text data outside of root node.");
          this.reportedTextBeforeRoot = true;
        }
        if (this.closedRoot && !this.reportedTextAfterRoot) {
          this.fail("text data outside of root node.");
          this.reportedTextAfterRoot = true;
        }
      }
      pushAttribNS(name, value) {
        var _a;
        const { prefix, local } = this.qname(name);
        const attr = { name, prefix, local, value };
        this.attribList.push(attr);
        (_a = this.attributeHandler) === null || _a === void 0 ? void 0 : _a.call(this, attr);
        if (prefix === "xmlns") {
          const trimmed = value.trim();
          if (this.currentXMLVersion === "1.0" && trimmed === "") {
            this.fail("invalid attempt to undefine prefix in XML 1.0");
          }
          this.topNS[local] = trimmed;
          nsPairCheck(this, local, trimmed);
        } else if (name === "xmlns") {
          const trimmed = value.trim();
          this.topNS[""] = trimmed;
          nsPairCheck(this, "", trimmed);
        }
      }
      pushAttribPlain(name, value) {
        var _a;
        const attr = { name, value };
        this.attribList.push(attr);
        (_a = this.attributeHandler) === null || _a === void 0 ? void 0 : _a.call(this, attr);
      }
      /**
       * End parsing. This performs final well-formedness checks and resets the
       * parser to a clean state.
       *
       * @returns this
       */
      end() {
        var _a, _b;
        if (!this.sawRoot) {
          this.fail("document must contain a root element.");
        }
        const { tags } = this;
        while (tags.length > 0) {
          const tag = tags.pop();
          this.fail(`unclosed tag: ${tag.name}`);
        }
        if (this.state !== S_BEGIN && this.state !== S_TEXT) {
          this.fail("unexpected end.");
        }
        const { text } = this;
        if (text.length !== 0) {
          (_a = this.textHandler) === null || _a === void 0 ? void 0 : _a.call(this, text);
          this.text = "";
        }
        this._closed = true;
        (_b = this.endHandler) === null || _b === void 0 ? void 0 : _b.call(this);
        this._init();
        return this;
      }
      /**
       * Resolve a namespace prefix.
       *
       * @param prefix The prefix to resolve.
       *
       * @returns The namespace URI or ``undefined`` if the prefix is not defined.
       */
      resolve(prefix) {
        var _a, _b;
        let uri = this.topNS[prefix];
        if (uri !== void 0) {
          return uri;
        }
        const { tags } = this;
        for (let index = tags.length - 1; index >= 0; index--) {
          uri = tags[index].ns[prefix];
          if (uri !== void 0) {
            return uri;
          }
        }
        uri = this.ns[prefix];
        if (uri !== void 0) {
          return uri;
        }
        return (_b = (_a = this.opt).resolvePrefix) === null || _b === void 0 ? void 0 : _b.call(_a, prefix);
      }
      /**
       * Parse a qname into its prefix and local name parts.
       *
       * @param name The name to parse
       *
       * @returns
       */
      qname(name) {
        const colon = name.indexOf(":");
        if (colon === -1) {
          return { prefix: "", local: name };
        }
        const local = name.slice(colon + 1);
        const prefix = name.slice(0, colon);
        if (prefix === "" || local === "" || local.includes(":")) {
          this.fail(`malformed name: ${name}.`);
        }
        return { prefix, local };
      }
      processAttribsNS() {
        var _a;
        const { attribList } = this;
        const tag = this.tag;
        {
          const { prefix, local } = this.qname(tag.name);
          tag.prefix = prefix;
          tag.local = local;
          const uri = tag.uri = (_a = this.resolve(prefix)) !== null && _a !== void 0 ? _a : "";
          if (prefix !== "") {
            if (prefix === "xmlns") {
              this.fail('tags may not have "xmlns" as prefix.');
            }
            if (uri === "") {
              this.fail(`unbound namespace prefix: ${JSON.stringify(prefix)}.`);
              tag.uri = prefix;
            }
          }
        }
        if (attribList.length === 0) {
          return;
        }
        const { attributes } = tag;
        const seen = /* @__PURE__ */ new Set();
        for (const attr of attribList) {
          const { name, prefix, local } = attr;
          let uri;
          let eqname;
          if (prefix === "") {
            uri = name === "xmlns" ? XMLNS_NAMESPACE : "";
            eqname = name;
          } else {
            uri = this.resolve(prefix);
            if (uri === void 0) {
              this.fail(`unbound namespace prefix: ${JSON.stringify(prefix)}.`);
              uri = prefix;
            }
            eqname = `{${uri}}${local}`;
          }
          if (seen.has(eqname)) {
            this.fail(`duplicate attribute: ${eqname}.`);
          }
          seen.add(eqname);
          attr.uri = uri;
          attributes[name] = attr;
        }
        this.attribList = [];
      }
      processAttribsPlain() {
        const { attribList } = this;
        const attributes = this.tag.attributes;
        for (const { name, value } of attribList) {
          if (attributes[name] !== void 0) {
            this.fail(`duplicate attribute: ${name}.`);
          }
          attributes[name] = value;
        }
        this.attribList = [];
      }
      /**
       * Handle a complete open tag. This parser code calls this once it has seen
       * the whole tag. This method checks for well-formeness and then emits
       * ``onopentag``.
       */
      openTag() {
        var _a;
        this.processAttribs();
        const { tags } = this;
        const tag = this.tag;
        tag.isSelfClosing = false;
        (_a = this.openTagHandler) === null || _a === void 0 ? void 0 : _a.call(this, tag);
        tags.push(tag);
        this.state = S_TEXT;
        this.name = "";
      }
      /**
       * Handle a complete self-closing tag. This parser code calls this once it has
       * seen the whole tag. This method checks for well-formeness and then emits
       * ``onopentag`` and ``onclosetag``.
       */
      openSelfClosingTag() {
        var _a, _b, _c;
        this.processAttribs();
        const { tags } = this;
        const tag = this.tag;
        tag.isSelfClosing = true;
        (_a = this.openTagHandler) === null || _a === void 0 ? void 0 : _a.call(this, tag);
        (_b = this.closeTagHandler) === null || _b === void 0 ? void 0 : _b.call(this, tag);
        const top = this.tag = (_c = tags[tags.length - 1]) !== null && _c !== void 0 ? _c : null;
        if (top === null) {
          this.closedRoot = true;
        }
        this.state = S_TEXT;
        this.name = "";
      }
      /**
       * Handle a complete close tag. This parser code calls this once it has seen
       * the whole tag. This method checks for well-formeness and then emits
       * ``onclosetag``.
       */
      closeTag() {
        const { tags, name } = this;
        this.state = S_TEXT;
        this.name = "";
        if (name === "") {
          this.fail("weird empty close tag.");
          this.text += "</>";
          return;
        }
        const handler = this.closeTagHandler;
        let l = tags.length;
        while (l-- > 0) {
          const tag = this.tag = tags.pop();
          this.topNS = tag.ns;
          handler === null || handler === void 0 ? void 0 : handler(tag);
          if (tag.name === name) {
            break;
          }
          this.fail("unexpected close tag.");
        }
        if (l === 0) {
          this.closedRoot = true;
        } else if (l < 0) {
          this.fail(`unmatched closing tag: ${name}.`);
          this.text += `</${name}>`;
        }
      }
      /**
       * Resolves an entity. Makes any necessary well-formedness checks.
       *
       * @param entity The entity to resolve.
       *
       * @returns The parsed entity.
       */
      parseEntity(entity) {
        if (entity[0] !== "#") {
          const defined = this.ENTITIES[entity];
          if (defined !== void 0) {
            return defined;
          }
          this.fail(this.isName(entity) ? "undefined entity." : "disallowed character in entity name.");
          return `&${entity};`;
        }
        let num = NaN;
        if (entity[1] === "x" && /^#x[0-9a-f]+$/i.test(entity)) {
          num = parseInt(entity.slice(2), 16);
        } else if (/^#[0-9]+$/.test(entity)) {
          num = parseInt(entity.slice(1), 10);
        }
        if (!this.isChar(num)) {
          this.fail("malformed character entity.");
          return `&${entity};`;
        }
        return String.fromCodePoint(num);
      }
    };
    exports.SaxesParser = SaxesParser2;
  }
});

// src/dav.mts
var import_saxes = __toESM(require_saxes(), 1);
import { createHash, randomBytes } from "node:crypto";

// src/content-limits.ts
var contentLimits = Object.freeze({
  "inlineBytes": 10485760,
  "novelBytes": 10485760,
  "novelMetadataBytes": 1048576,
  "rpcEnvelopeBytes": 65536,
  "catalogItems": 1e5,
  "mangaPages": 1e5,
  "labelCharacters": 4096,
  "metadataCharacters": 1048576,
  "idCharacters": 65536,
  "cursorCharacters": 65536,
  "resourceTokenCharacters": 262144,
  "upstreamUrlCharacters": 65536,
  "urlCharacters": 266240,
  "httpHeaderBytes": 294912,
  "headerValueCharacters": 65536,
  "imageBytes": 52428800,
  "coverBytes": 52428800,
  "hlsBytes": 10485760,
  "sourceHtmlBytes": 67108864,
  "cacheEntryBytes": 67108864,
  "cacheTotalBytes": 1073741824,
  "sourceDecodePixels": 1e8,
  "novelAttemptSeconds": 90,
  "contentTimeoutSeconds": 300,
  "readerWaitSeconds": 330,
  "localFileBytes": 2147483648,
  "localExpandedBytes": 17179869184,
  "localEntries": 2e5,
  "epubContainerBytes": 67108864,
  "epubXhtmlBytes": 134217728,
  "epubMetadataBytes": 16777216,
  "epubResourceBytes": 104857600,
  "epubBlocks": 1e6,
  "epubDepth": 512,
  "epubNodes": 2e6,
  "epubTableRows": 1e5,
  "epubTableColumns": 1e4,
  "shelfItems": 1e4,
  "pluginArtifactBytes": 268435456,
  "pluginBatchBytes": 2147483648,
  "pluginArchiveBytes": 268435456,
  "pluginArchiveEntryBytes": 268435456,
  "pluginArchiveExpandedBytes": 536870912,
  "pluginArchiveEntries": 1e5
});

// src/dav.mts
var DavError = class extends Error {
};
var DirectoryUnavailable = class extends DavError {
};
var digest = (value) => createHash("sha256").update(value).digest("base64url");
var parent = (path) => path.slice(0, Math.max(0, path.lastIndexOf("/")));
var basename = (path) => path.slice(path.lastIndexOf("/") + 1);
var collator = new Intl.Collator("zh-CN", { numeric: true, sensitivity: "base" });
var properties = '<?xml version="1.0" encoding="utf-8"?><propfind xmlns="DAV:"><prop><resourcetype/><getlastmodified/></prop></propfind>';
var DavHeaders = class extends Headers {
  toJSON() {
    return { depth: this.get("depth"), "content-type": this.get("content-type") };
  }
};
function validSegment(value) {
  return value !== "" && value !== "." && value !== ".." && !/[/\\\x00-\x1f\x7f]/u.test(value);
}
function checkPath(path) {
  if (typeof path !== "string" || path !== "" && !path.split("/").every(validSegment)) {
    throw new DavError("文件路径无效，请重新打开目录。");
  }
}
function segments(url) {
  const parts = url.pathname.split("/").slice(1).map(decodeURIComponent);
  if (parts.at(-1) === "") parts.pop();
  if (!parts.every(validSegment)) throw new DavError("WebDAV 路径无效。");
  return parts;
}
function normalize(input) {
  const { url, username, password } = input;
  if (typeof url !== "string" || typeof username !== "string" || typeof password !== "string" || !/^https?:\/\//iu.test(url) || /[?#\\\x00-\x1f]/u.test(url) || !URL.canParse(url)) {
    throw new DavError("请填写完整的 HTTP 或 HTTPS 目录地址，不含查询或片段。");
  }
  const root = new URL(url);
  if (root.username || root.password || /[:\r\n]/u.test(username) || !username && password) {
    throw new DavError("请将账号和密码填在各自的输入框内，用户名不能含冒号。");
  }
  try {
    root.pathname = "/" + segments(root).map((part) => encodeURIComponent(part) + "/").join("");
  } catch {
    throw new DavError("请检查目录地址中的特殊字符和百分号编码。");
  }
  return { url: root.href, username, password };
}
function childName(base, root, href) {
  if (!href || /[?#\\\x00-\x1f]/u.test(href) || /(^|\/)(?:\.|%2e){2}(?:\/|$)/iu.test(href)) return;
  try {
    const url = new URL(href, base);
    if (url.origin !== base.origin || url.username || url.password) return;
    const path = segments(url);
    if (root.some((part, i) => part !== path[i])) return;
    if (path.length === root.length) return "";
    if (path.length === root.length + 1) return path.at(-1);
  } catch {
    return;
  }
}
function statusOk(status) {
  return /^HTTP\/[\d.]+\s+2\d\d(?:\s|$)/iu.test(status);
}
function parseDirectory(xml, base, path) {
  const parser = new import_saxes.SaxesParser({ xmlns: true });
  const root = segments(base);
  const entries = /* @__PURE__ */ new Map();
  const tags = [];
  let href = "", status = "", text = "", propStatus = "", modified = "", date = "";
  let folder = false, collection = false, success = false, hasProps = false, hasType = false, typed = false;
  parser.on("doctype", () => {
    throw new DavError("不支持含 DTD 的 WebDAV 目录。");
  });
  parser.on("opentag", (tag) => {
    const key = tag.uri === "DAV:" || tag.uri === "" ? tag.local : "-";
    tags.push(key);
    text = "";
    if (tags.length === 1 && key !== "multistatus") throw new DavError("返回内容不是 WebDAV 目录。");
    if (tags.length === 2 && key === "response") {
      href = status = date = "";
      folder = success = hasProps = typed = false;
    } else if (tags.length === 3 && key === "propstat") {
      propStatus = modified = "";
      collection = hasType = false;
      hasProps = true;
    } else if (tags.length === 5 && tags.slice(2).join("/") === "propstat/prop/resourcetype") {
      hasType = true;
    } else if (tags.length === 6 && tags.slice(2).join("/") === "propstat/prop/resourcetype/collection") {
      collection = true;
    }
  });
  parser.on("text", (value) => {
    text += value;
  });
  parser.on("cdata", (value) => {
    text += value;
  });
  parser.on("closetag", () => {
    const key = tags.pop();
    if (tags[1] === "response") {
      if (tags.length === 2 && key === "href") href = text.trim();
      if (tags.length === 2 && key === "status") status = text.trim();
      if (tags.length === 3 && tags[2] === "propstat" && key === "status") propStatus = text.trim();
      if (tags.length === 4 && tags[3] === "prop" && key === "getlastmodified") modified = text.trim();
      if (tags.length === 2 && key === "propstat" && statusOk(propStatus)) {
        success = true;
        folder ||= collection;
        typed ||= hasType;
        if (modified) date = modified;
      }
    }
    if (tags.length !== 1 || key !== "response") return;
    const name = childName(base, root, href);
    const readable = (!status || statusOk(status)) && (hasProps ? success : !!status);
    if (name === "") {
      if (!readable) throw new DirectoryUnavailable("无法读取此目录，请检查访问权限。");
      if (typed && !folder) throw new DirectoryUnavailable("请使用 WebDAV 目录地址，不能选择单个文件。");
      return;
    }
    if (!readable || !name?.trim()) return;
    const time = Date.parse(date);
    entries.set(name, {
      name,
      path: path ? path + "/" + name : name,
      directory: folder || href.endsWith("/"),
      updatedAt: Number.isFinite(time) ? new Date(time).toISOString() : null
    });
  });
  try {
    parser.write(xml.trim()).close();
  } catch (error) {
    if (error instanceof DavError) throw error;
    throw new DavError("服务器返回的 WebDAV 目录格式有误。");
  }
  return [...entries.values()].sort((a, b) => collator.compare(a.name, b.name) || (a.name < b.name ? -1 : 1));
}
async function readBytes(response, limit) {
  if (!response.body) throw new DavError("服务器返回了空文件。");
  const reader = response.body.getReader();
  const parts = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) return Buffer.concat(parts, size);
      size += value.length;
      if (size > limit) throw new DavError("文件或目录超过读取上限，请拆分后重试。");
      parts.push(value);
    }
  } finally {
    await reader.cancel().catch(() => {
    });
  }
}
var Dav = class {
  constructor(ctx2, settings, imageKey = randomBytes(32)) {
    this.ctx = ctx2;
    this.settings = settings;
    this.imageKey = imageKey;
    this.scope = digest(JSON.stringify([settings.url, settings.username]));
  }
  ctx;
  settings;
  imageKey;
  scope;
  lifetime = new AbortController();
  disconnect() {
    this.lifetime.abort();
  }
  url(path, directory2 = false) {
    if (this.lifetime.signal.aborted) throw new DavError("WebDAV 连接已切换，请刷新目录。");
    checkPath(path);
    return this.settings.url + path.split("/").map(encodeURIComponent).join("/") + (directory2 && path ? "/" : "");
  }
  headers() {
    const { username, password } = this.settings;
    const headers = new DavHeaders();
    if (username) headers.set("Authorization", "Basic " + Buffer.from(username + ":" + password).toString("base64"));
    return headers;
  }
  async list(path) {
    const url = new URL(this.url(path, true));
    const bytes = await this.read(url, "PROPFIND", contentLimits.sourceHtmlBytes);
    return parseDirectory(bytes.toString("utf8"), url, path);
  }
  file(path, limit) {
    return this.read(new URL(this.url(path)), "GET", limit);
  }
  async read(url, method, limit) {
    const headers = this.headers();
    if (method === "PROPFIND") {
      headers.set("Depth", "1");
      headers.set("Content-Type", "application/xml; charset=utf-8");
    }
    try {
      const result = await this.ctx.http.fetch(url, {
        method,
        headers,
        redirect: "manual",
        proxyMode: "direct",
        signal: AbortSignal.any([this.lifetime.signal, AbortSignal.timeout(contentLimits.novelAttemptSeconds * 1e3)]),
        ...method === "PROPFIND" ? { body: properties } : {}
      });
      if (result.status !== (method === "PROPFIND" ? 207 : 200) || method === "GET" && /^text\/html\b/iu.test(result.headers.get("content-type") ?? "")) {
        await result.body?.cancel();
        if (result.status === 401) throw new DavError("访问被拒绝，请检查账号和应用密码。");
        if (result.status === 403) throw new DirectoryUnavailable("访问被拒绝，请检查目录读取权限。");
        if (result.status === 404) throw new DirectoryUnavailable("找不到目录或文件，请检查地址或刷新目录。");
        if (result.status >= 300 && result.status < 400) throw new DavError("地址发生跳转，请直接填写最终的 WebDAV 地址。");
        throw new DavError("请确认地址指向 WebDAV 服务，且文件可读（HTTP " + result.status + "）。");
      }
      return await readBytes(result, limit);
    } catch (error) {
      if (error instanceof DavError) throw error;
      throw new DavError("无法连接 WebDAV，请检查服务地址、网络和证书。");
    }
  }
};

// src/library.mts
var images = /* @__PURE__ */ new Map([["jpg", "image/jpeg"], ["jpeg", "image/jpeg"], ["png", "image/png"], ["webp", "image/webp"], ["gif", "image/gif"]]);
var audio = /* @__PURE__ */ new Map([
  ["mp3", "audio/mpeg"],
  ["m4a", "audio/mp4"],
  ["m4b", "audio/mp4"],
  ["flac", "audio/flac"],
  ["aac", "audio/aac"],
  ["wav", "audio/wav"],
  ["ogg", "audio/ogg"],
  ["opus", "audio/ogg"],
  ["wma", "audio/x-ms-wma"]
]);
var video = /* @__PURE__ */ new Map([
  ["mp4", "video/mp4"],
  ["m4v", "video/mp4"],
  ["mov", "video/quicktime"],
  ["mkv", "video/x-matroska"],
  ["webm", "video/webm"],
  ["avi", "video/x-msvideo"],
  ["ts", "video/mp2t"],
  ["flv", "video/x-flv"],
  ["wmv", "video/x-ms-wmv"]
]);
var texts = /* @__PURE__ */ new Set(["txt", "text", "md", "markdown"]);
var extension = (name) => /\.([a-z0-9]+)$/iu.exec(name)?.[1]?.toLowerCase() ?? "";
var stem = (name) => name.replace(/\.[^.]+$/u, "").trim() || name;
var imageType = (name) => images.get(extension(name));
var mediaType = (name) => audio.get(extension(name)) ?? video.get(extension(name));
function token(...values) {
  return Buffer.from(JSON.stringify(values)).toString("base64url");
}
function unpack(value, type, scope, count) {
  try {
    const data = JSON.parse(Buffer.from(value, "base64url").toString("utf8"));
    if (Array.isArray(data) && data.length === count + 2 && data[0] === type && data[1] === scope && data.every((part) => typeof part === "string") && token(...data) === value) return data.slice(2);
  } catch {
  }
  throw new DavError("此条目不属于当前连接，请重新打开 WebDAV 目录。");
}
async function directory(dav, path) {
  const entries = await dav.list(path);
  const folders = entries.filter((entry) => entry.directory);
  const files = entries.filter((entry) => !entry.directory);
  const pictures = files.filter((entry) => imageType(entry.name));
  const byName = new Map(pictures.map((entry) => [stem(entry.name).toLowerCase(), entry]));
  const folderCover = byName.get("cover") ?? byName.get("folder");
  const items = [];
  const used = /* @__PURE__ */ new Set();
  for (const file of files) {
    const ext = extension(file.name);
    const kind = texts.has(ext) ? "novel" : audio.has(ext) ? "audio" : video.has(ext) ? "video" : null;
    if (!kind) continue;
    const title = stem(file.name);
    const cover = byName.get(title.toLowerCase()) ?? folderCover ?? null;
    if (cover) used.add(cover);
    items.push({ id: token("item", dav.scope, kind, file.path), kind, path: file.path, title, cover, pages: [], updatedAt: file.updatedAt });
  }
  const pages = pictures.filter((entry) => !used.has(entry));
  if (pages.length) {
    const title = basename(path) || decodeURIComponent(new URL(dav.settings.url).pathname.split("/").at(-2) || "") || "根目录图片";
    items.unshift({
      id: token("item", dav.scope, "manga", path),
      kind: "manga",
      path,
      title,
      updatedAt: pages.reduce((latest, entry) => entry.updatedAt && (!latest || entry.updatedAt > latest) ? entry.updatedAt : latest, null),
      cover: folderCover ?? pages[0],
      pages
    });
  }
  return { folders, items };
}
async function resolveItem(dav, id) {
  const [kind, path] = unpack(id, "item", dav.scope, 2);
  checkPath(path);
  const { items } = await directory(dav, kind === "manga" ? path : parent(path));
  const item = items.find((item2) => item2.id === id);
  if (!item) throw new DavError("文件已移动或删除，请刷新目录。");
  return item;
}
async function find(dav, query, cursor, pageSize) {
  const needle = query.trim().normalize("NFKC").toLowerCase();
  const scope = digest(dav.scope + "\0" + needle);
  const items = [];
  let [path = "", after = ""] = cursor === null ? [] : unpack(cursor, "search", scope, 2);
  checkPath(path);
  const pending = /* @__PURE__ */ new Map();
  const stopAt = Date.now() + 8e3;
  let scanned = 0;
  while (true) {
    let folders = pending.get(path);
    if (!folders) {
      if (Date.now() >= stopAt || scanned >= 24 && items.length > 0) {
        return { items, nextCursor: token("search", scope, path, after) };
      }
      scanned++;
      const listing = await directory(dav, path).catch((error) => {
        if (!path || !(error instanceof DirectoryUnavailable)) throw error;
        return { items: [], folders: [] };
      });
      const returning = after.startsWith("dir:");
      const start = !after ? 0 : returning ? listing.folders.findIndex((entry) => entry.name === after.slice(4)) + 1 : listing.items.findIndex((item) => item.id === after) + 1;
      if (after && !start) throw new DavError("搜索期间目录发生变化，请重新搜索。");
      if (!returning) {
        for (const item of listing.items.slice(start)) {
          if (!(item.title + "\n" + basename(item.path)).normalize("NFKC").toLowerCase().includes(needle)) continue;
          items.push(item);
          if (items.length === pageSize) {
            const done = !path && item === listing.items.at(-1) && !listing.folders.length;
            return { items, nextCursor: done ? null : token("search", scope, path, item.id) };
          }
        }
      }
      folders = listing.folders.slice(returning ? start : 0).map((entry) => entry.path).reverse();
      pending.set(path, folders);
    }
    const child = folders.pop();
    if (child) {
      path = child;
      after = "";
      continue;
    }
    pending.delete(path);
    if (!path) return { items, nextCursor: null };
    after = "dir:" + basename(path);
    path = parent(path);
  }
}
function single(item) {
  return { id: digest(item.id + "/file"), title: item.title, text: null };
}
function decodeText(bytes) {
  if (bytes[0] === 255 && bytes[1] === 254) return new TextDecoder("utf-16le").decode(bytes);
  if (bytes[0] === 254 && bytes[1] === 255) return new TextDecoder("utf-16be").decode(bytes);
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return new TextDecoder("gb18030").decode(bytes);
  }
}
async function book(dav, item) {
  const bytes = await dav.file(item.path, contentLimits.cacheEntryBytes);
  const source = decodeText(bytes).replace(/\r\n?/gu, "\n");
  if (!source.trim() || source.includes("\0") || /^\s*<(?:!doctype html|html)\b/iu.test(source)) {
    throw new DavError("文件为空或不是可阅读的文本。");
  }
  const parts = [];
  const headings = /^[ \t　]*(?:第[零〇一二两三四五六七八九十百千万\d]+[章回节卷篇部集]|chapter[ \t]+\d+\b|#{1,6}[ \t]+)[^\n]{0,160}$/gimu;
  let start = 0, title = item.title;
  function append(end) {
    let offset = start;
    while (end > offset) {
      let stop = end;
      if (end - offset > contentLimits.novelBytes / 3 && Buffer.byteLength(source.slice(offset, end)) > contentLimits.novelBytes) {
        stop = offset + Math.floor(contentLimits.novelBytes / 3);
        const newline = source.lastIndexOf("\n", stop);
        if (newline > offset + (stop - offset) / 2) stop = newline + 1;
        if (/[\ud800-\udbff]/u.test(source[stop - 1])) stop--;
      }
      const text = source.slice(offset, stop).trim();
      if (text) parts.push({ id: digest(item.id + "/text/" + offset), title: offset === start ? title : title + "（续）", text });
      offset = stop;
    }
  }
  for (const match of source.matchAll(headings)) {
    append(match.index);
    start = match.index;
    title = match[0].trim().replace(/^#+\s+/u, "") || item.title;
  }
  append(source.length);
  return parts;
}
var Books = class {
  last;
  clear() {
    this.last = void 0;
  }
  async parts(dav, item, refresh = false) {
    if (item.kind !== "novel") return [single(item)];
    const key = item.id + "/" + item.updatedAt;
    if (!refresh && this.last?.key === key && this.last.until > Date.now()) return this.last.value;
    const value = book(dav, item);
    this.last = { key, until: Date.now() + 12e4, value };
    try {
      return await value;
    } catch (error) {
      if (this.last?.value === value) this.clear();
      throw error;
    }
  }
};

// src/resources.mts
import { createHmac, randomBytes as randomBytes2 } from "node:crypto";
import { once } from "node:events";
import { createServer, get as httpGet } from "node:http";
import { get as httpsGet } from "node:https";
import { pipeline } from "node:stream";
function mime(bytes) {
  if (bytes.subarray(0, 3).equals(Buffer.from([255, 216, 255]))) return "image/jpeg";
  if (bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) return "image/png";
  if (/^GIF8[79]a/u.test(bytes.toString("ascii", 0, 6))) return "image/gif";
  if (bytes.toString("ascii", 0, 4) === "RIFF" && bytes.toString("ascii", 8, 12) === "WEBP") return "image/webp";
  throw new DavError("服务器没有返回可读取的图片。");
}
var Resources = class {
  key = randomBytes2(32);
  mediaServer;
  origin;
  idle;
  streams = 0;
  close() {
    this.key = randomBytes2(32);
    clearTimeout(this.idle);
    this.mediaServer?.close();
    this.mediaServer?.closeAllConnections();
    this.mediaServer = this.origin = void 0;
    this.streams = 0;
  }
  sign(value, key = this.key) {
    return createHmac("sha256", key).update(value).digest("base64url");
  }
  image(dav, entry) {
    const url = dav.url(entry.path);
    if (!dav.settings.username) return dav.ctx.resource.proxy({
      kind: "image",
      url,
      headers: {},
      proxyMode: "direct",
      resourceTransform: "sniff-image-content-type-v1"
    });
    return dav.ctx.resource.proxy({
      kind: "image",
      url,
      headers: {},
      handler: "dav-image",
      params: { proof: this.sign(url, dav.imageKey) }
    });
  }
  async readImage(dav, request) {
    const url = request.url;
    if (request.handler !== "dav-image" || typeof url !== "string" || !url.startsWith(dav.settings.url) || !imageType(url) || request.params?.proof !== this.sign(url, dav.imageKey)) {
      throw new DavError("图片链接已失效，请刷新目录。");
    }
    const path = url.slice(dav.settings.url.length).split("/").map(decodeURIComponent).join("/");
    if (dav.url(path) !== url) throw new DavError("图片路径无效。");
    const bytes = await dav.file(path, contentLimits.imageBytes);
    return { bytes, mimeType: mime(bytes) };
  }
  async media(dav, item) {
    const kind = item.kind;
    let url = dav.url(item.path);
    if (dav.settings.username) {
      this.origin ??= this.listen(dav);
      const origin = await this.origin;
      const file = Buffer.from(item.path).toString("base64url");
      url = origin + "/" + this.sign(file) + "/" + file;
      this.touch();
    }
    return {
      url: dav.ctx.resource.proxy({ kind, url, headers: {}, proxyMode: "direct" }),
      resourceType: kind,
      resourcePolicy: "sessionOnly",
      mimeType: mediaType(item.path) ?? null,
      headers: {},
      expiresAt: null
    };
  }
  touch() {
    clearTimeout(this.idle);
    if (this.streams) return;
    this.idle = setTimeout(() => {
      this.mediaServer?.close();
      this.mediaServer = this.origin = void 0;
    }, 30 * 6e4).unref();
  }
  async listen(dav) {
    let host = "";
    const server = createServer((request, response) => {
      const match = /^\/([A-Za-z0-9_-]{43})\/([A-Za-z0-9_-]+)$/u.exec(request.url ?? "");
      if (server !== this.mediaServer || request.headers.host !== host || request.method !== "GET" || !match || match[1] !== this.sign(match[2])) {
        return response.writeHead(404).end();
      }
      const path = Buffer.from(match[2], "base64url").toString("utf8");
      const type = mediaType(path);
      if (!type) return response.writeHead(404).end();
      const url = new URL(dav.url(path));
      const headers = dav.headers();
      for (const name of ["range", "if-range"]) {
        const value = request.headers[name];
        if (typeof value === "string") headers.set(name, value);
      }
      const get = url.protocol === "https:" ? httpsGet : httpGet;
      const upstream = get(url, { headers: Object.fromEntries(headers) }, (remote) => {
        const status = remote.statusCode ?? 502;
        if (status !== 200 && status !== 206 || /^text\/html\b/iu.test(remote.headers["content-type"] ?? "")) {
          remote.destroy();
          if (status === 416 && remote.headers["content-range"]) response.setHeader("Content-Range", remote.headers["content-range"]);
          return response.writeHead(status === 416 || status === 404 ? status : 502).end();
        }
        for (const name of ["accept-ranges", "content-range", "content-length", "last-modified", "etag"]) {
          const value = remote.headers[name];
          if (value) response.setHeader(name, value);
        }
        response.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store" });
        pipeline(remote, response, () => upstream.destroy());
      });
      upstream.setTimeout(6e4, () => upstream.destroy());
      upstream.on("error", () => {
        if (!response.headersSent) response.writeHead(502).end();
        else response.destroy();
      });
      this.streams++;
      this.touch();
      response.on("close", () => {
        upstream.destroy();
        if (server !== this.mediaServer) return;
        this.streams--;
        this.touch();
      });
    });
    this.mediaServer = server;
    server.listen(0, "127.0.0.1").unref();
    try {
      await once(server, "listening");
      const address = server.address();
      if (!address || typeof address === "string") throw new DavError("无法打开私有媒体。");
      host = "127.0.0.1:" + address.port;
      return "http://" + host;
    } catch (error) {
      this.close();
      throw error;
    }
  }
};

// src/setup.mts
import { randomBytes as randomBytes4 } from "node:crypto";
import { once as once2 } from "node:events";
import { createServer as createServer2 } from "node:http";

// src/storage.mts
import { createCipheriv, createDecipheriv, randomBytes as randomBytes3 } from "node:crypto";
import { mkdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
var invalid = () => new DavError("无法读取已保存的 WebDAV 连接，请重新填写或清除本机连接。");
function decode(value, length) {
  if (typeof value !== "string" || !value) throw invalid();
  const bytes = Buffer.from(value, "base64url");
  if (bytes.toString("base64url") !== value || length !== void 0 && bytes.length !== length) throw invalid();
  return bytes;
}
var ConnectionStore = class {
  constructor(ctx2) {
    this.ctx = ctx2;
    this.file = join(ctx2.dataDir, "webdav.json");
    this.keyFile = join(ctx2.dataDir, "webdav.key");
  }
  ctx;
  file;
  keyFile;
  async key(create) {
    if (create) {
      try {
        await writeFile(this.keyFile, randomBytes3(32), { flag: "wx", mode: 384 });
      } catch (error) {
        if (error.code !== "EEXIST") throw error;
      }
    }
    const key = await readFile(this.keyFile);
    if (key.length !== 32) throw invalid();
    return key;
  }
  async load() {
    const text = await readFile(this.file, "utf8").catch((error) => {
      if (error.code !== "ENOENT") throw error;
      return void 0;
    });
    if (text === void 0) return;
    const stored = JSON.parse(text);
    if (stored.version === void 0 && typeof stored.password === "string") {
      const dav = new Dav(this.ctx, normalize(stored));
      await this.save(dav);
      return dav;
    }
    if (stored.version !== 2) throw invalid();
    const decipher = createDecipheriv("aes-256-gcm", await this.key(false), decode(stored.iv, 12));
    decipher.setAuthTag(decode(stored.tag, 16));
    const bytes = Buffer.concat([decipher.update(decode(stored.data)), decipher.final()]);
    const { settings, imageKey } = JSON.parse(bytes.toString("utf8"));
    return new Dav(this.ctx, normalize(settings), decode(imageKey, 32));
  }
  async save(dav) {
    await mkdir(this.ctx.dataDir, { recursive: true, mode: 448 });
    const iv = randomBytes3(12);
    const cipher = createCipheriv("aes-256-gcm", await this.key(true), iv);
    const payload = JSON.stringify({ settings: dav.settings, imageKey: dav.imageKey.toString("base64url") });
    const data = Buffer.concat([cipher.update(payload, "utf8"), cipher.final()]);
    const record = JSON.stringify({
      version: 2,
      iv: iv.toString("base64url"),
      tag: cipher.getAuthTag().toString("base64url"),
      data: data.toString("base64url")
    });
    const temp = this.file + "." + randomBytes3(12).toString("hex");
    try {
      await writeFile(temp, record, { flag: "wx", mode: 384 });
      await rename(temp, this.file);
    } finally {
      await rm(temp, { force: true });
    }
  }
  async clear() {
    await rm(this.file, { force: true });
    await rm(this.keyFile, { force: true });
  }
};

// src/setup.mts
function escape(value) {
  return value.replaceAll("&", "&amp;").replaceAll('"', "&quot;").replaceAll("<", "&lt;").replaceAll(">", "&gt;");
}
function html(response, body) {
  response.writeHead(200, {
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "no-store",
    "Referrer-Policy": "same-origin",
    "X-Content-Type-Options": "nosniff",
    "Content-Security-Policy": "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'; style-src 'unsafe-inline'"
  });
  response.end('<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>WebDAV 连接</title><style>html{color-scheme:light dark;font:16px/1.55 system-ui;accent-color:#13776c}body{max-width:28rem;margin:5vh auto;padding:0 1.25rem}h1{font-size:1.45rem}p{font-size:.9rem;opacity:.85}label{display:block;margin:.9rem 0}input:not([type=checkbox]),button{box-sizing:border-box;width:100%;padding:.7rem;margin-top:.25rem;font:inherit;border-radius:.55rem;border:1px solid #8888}button{border:0;background:#106c61;color:white;cursor:pointer}button[value=clear]{background:transparent;color:inherit;border:1px solid #8888}strong{color:light-dark(#af3029,#ff9993)}</style><main>' + body + "</main></html>");
}
function form(settings, canClear, hasPassword, message2 = "") {
  return "<h1>连接 WebDAV</h1><p>填写要浏览的目录地址。仅列出目录和读取文件，匿名访问可留空账号和密码。</p>" + (message2 ? '<strong role="alert">' + escape(message2) + "</strong>" : "") + '<form method="post" autocomplete="off"><label>WebDAV 目录地址<input type="url" name="url" required placeholder="https://nas.example.com/dav/书库/" value="' + escape(settings?.url ?? "") + '"></label><label>用户名<input name="username" autocapitalize="none" value="' + escape(settings?.username ?? "") + '"></label><label>密码或应用专用密码<input type="password" name="password" autocomplete="new-password"></label>' + (hasPassword ? "<p>地址和用户名不变时，密码留空会沿用已保存的密码。</p>" : "") + '<p>连接成功后，地址、账号和密码会自动保存到本机，下次打开时自动登录。建议使用只读账号和应用专用密码。</p><label><input type="checkbox" name="http"> 允许在可信网络中使用 HTTP 明文传输账号和密码</label><button name="action" value="connect">测试并保存</button>' + (canClear ? '<button formnovalidate name="action" value="clear">断开并清除本机连接</button>' : "") + "</form>";
}
async function readForm(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 64 * 1024) throw new DavError("表单过长。");
    chunks.push(chunk);
  }
  return new URLSearchParams(Buffer.concat(chunks).toString("utf8"));
}
var Connection = class {
  constructor(ctx2, onChange) {
    this.ctx = ctx2;
    this.onChange = onChange;
    this.store = new ConnectionStore(ctx2);
  }
  ctx;
  onChange;
  store;
  current;
  closeForm;
  unreadable = false;
  get() {
    return this.current ??= this.store.load().catch(() => {
      this.unreadable = true;
      this.ctx.log.warn("webdav_settings_unreadable");
      return void 0;
    });
  }
  async replace(dav) {
    const old = await this.get();
    if (dav) await this.store.save(dav);
    else await this.store.clear();
    old?.disconnect();
    this.onChange();
    this.unreadable = false;
    this.current = Promise.resolve(dav);
  }
  close() {
    this.closeForm?.();
    void this.current?.then((dav) => dav?.disconnect());
  }
  async configure() {
    const active = await this.get();
    const saved = active?.settings;
    this.closeForm?.();
    const canClear = !!saved || this.unreadable;
    const path = "/" + randomBytes4(24).toString("base64url");
    let host = "", busy = false, closed = false;
    const server = createServer2({ requestTimeout: 15e3 }, async (request, response) => {
      if (closed || request.headers.host !== host || request.url !== path) return response.writeHead(404).end();
      if (request.method === "GET") return html(response, form(saved, canClear, !!saved?.password));
      if (request.method !== "POST" || request.headers.origin !== "http://" + host || !/^application\/x-www-form-urlencoded\b/iu.test(request.headers["content-type"] ?? "")) return response.writeHead(403).end();
      if (busy) return response.writeHead(409).end();
      busy = true;
      let candidate = saved;
      try {
        const fields = await readForm(request);
        if (closed) return response.writeHead(410).end();
        const action = fields.get("action") ?? "connect";
        const clear = action === "clear";
        if (!clear && action !== "connect") return response.writeHead(400).end();
        let next;
        if (!clear) {
          candidate = normalize({
            url: fields.get("url")?.trim() ?? "",
            username: fields.get("username") ?? "",
            password: fields.get("password") ?? ""
          });
          if (!candidate.password && candidate.username && saved?.password) {
            if (candidate.url !== saved.url || candidate.username !== saved.username) {
              throw new DavError("目录地址或用户名已变更，请重新输入密码。");
            }
            candidate.password = saved.password;
          }
          if (candidate.username && candidate.url.startsWith("http:") && !fields.has("http")) {
            throw new DavError("请改用 HTTPS，或确认允许在可信网络中使用 HTTP。");
          }
          const sameLogin = candidate.url === saved?.url && candidate.username === saved.username && candidate.password === saved.password;
          next = new Dav(this.ctx, candidate, sameLogin ? active?.imageKey : void 0);
          await next.list("");
        }
        if (closed) return response.writeHead(410).end();
        await this.replace(next);
        html(response, "<h1>" + (clear ? "已清除本机连接" : "连接成功，已保存到本机") + "</h1><p>请关闭此窗口，返回发现页后点击「打开书库」。</p>");
        close();
      } catch (error) {
        html(response, form(candidate, canClear, !!saved?.password, error instanceof DavError ? error.message : "未能更新本机连接，请检查存储权限后重试。"));
      } finally {
        busy = false;
      }
    });
    const close = () => {
      if (closed) return;
      closed = true;
      if (this.closeForm === close) this.closeForm = void 0;
      clearTimeout(timer);
      server.close();
    };
    const timer = setTimeout(close, 5 * 6e4).unref();
    this.closeForm = close;
    try {
      server.listen(0, "127.0.0.1").unref();
      await once2(server, "listening");
      const address = server.address();
      if (!address || typeof address === "string") throw new DavError("无法打开本机连接窗口。");
      host = "127.0.0.1:" + address.port;
      const browser = this.ctx.webview;
      const show = async (page) => {
        await page.navigate("http://" + host + path);
        await page.show();
      };
      if (typeof browser.withPage === "function") await browser.withPage({ visible: true, timeoutMs: 6e4 }, show);
      else await show(await browser.open({ visible: true }));
    } catch (error) {
      close();
      throw error;
    }
  }
};

// src/index.mts
var ctx;
var connection;
var books = new Books();
var resources = new Resources();
function invalidate() {
  books.clear();
  resources.close();
}
async function activate(context) {
  connection?.close();
  invalidate();
  ctx = context;
  connection = new Connection(ctx, invalidate);
}
async function withLibrary(action) {
  try {
    const dav = await connection.get();
    if (!dav) throw new DavError("请先在 WebDAV 发现页连接书库。");
    return await action(dav);
  } catch (error) {
    if (!(error instanceof DavError)) throw error;
    return ctx.errors.raise({ code: "source_access_blocked", message: error.message });
  }
}
function summary(dav, item) {
  const folder = item.kind === "manga" ? item.path : parent(item.path);
  return {
    id: item.id,
    title: item.title,
    contentKind: item.kind,
    coverOrientation: "portrait",
    author: null,
    url: null,
    coverUrl: item.cover ? resources.image(dav, item.cover) : null,
    description: null,
    language: null,
    status: "unknown",
    access: "unknown",
    chapterCount: item.kind === "novel" ? null : 1,
    wordCount: null,
    publishedAt: null,
    updatedAt: item.updatedAt,
    latestChapter: null,
    categories: [],
    tags: [],
    attributes: [{ key: "path", label: "所在目录", value: "/" + folder }]
  };
}
function category(title, target, icon = "category") {
  return { id: digest(target), title, target, count: null, url: null, icon };
}
function actions(...categories) {
  return { type: "categoryCollection", id: "actions", layout: "chips", categories };
}
function document(...components) {
  return { kind: "document", document: { components } };
}
function message(text) {
  return { type: "text", id: "message", text };
}
var connect = category("连接 WebDAV", "configure", "globe");
var open = category("打开书库", "root", "books");
function folderTarget(dav, path, offset = 0) {
  return token("folder", dav.scope, path, String(offset));
}
async function browse(dav, request) {
  const { target, cursor, collectionId, pageSize } = request;
  const [path = "", position = "0"] = !target || target === "root" ? [] : unpack(target, "folder", dav.scope, 2);
  const offset = Number(position);
  if (!Number.isSafeInteger(offset) || offset < 0) throw new DavError("文件夹分页已失效。");
  const { folders, items } = await directory(dav, path);
  const here = folderTarget(dav, path, offset);
  const id = "files-" + digest(here);
  const previous = cursor ? unpack(cursor, "more", id, 1)[0] : null;
  const start = previous ? items.findIndex((item) => item.id === previous) + 1 : 0;
  if (cursor && (!start || collectionId !== id) || !cursor && collectionId) throw new DavError("目录有变动，请刷新后重试。");
  const values = items.slice(start, start + pageSize).map((item) => ({
    content: summary(dav, item),
    rank: null,
    recommendation: null,
    metric: item.kind === "manga" ? { label: "图片", value: String(item.pages.length) } : { label: "格式", value: basename(item.path).split(".").at(-1).toUpperCase() }
  }));
  const continuation = start + values.length < items.length ? { target: here, cursor: token("more", id, values.at(-1).content.id) } : null;
  if (cursor) return { kind: "append", collectionId: id, continuation, items: values };
  const components = [];
  if (path) {
    components.push(actions(category("上级目录", folderTarget(dav, parent(path))), open));
  } else {
    components.push(actions(category("连接设置", "manage", "system"), category("刷新目录", "root", "books")));
    components.push({ type: "searchInput", id: "search", label: "搜索书库", placeholder: "输入文件名或图册名", submitLabel: "搜索" });
  }
  if (folders.length) {
    const links = folders.slice(offset, offset + 30).map((folder) => category(folder.name, folderTarget(dav, folder.path)));
    if (offset) links.unshift(category("上一页文件夹", folderTarget(dav, path, Math.max(0, offset - 30))));
    if (offset + 30 < folders.length) links.push(category("下一页文件夹", folderTarget(dav, path, offset + 30)));
    components.push({
      type: "section",
      id: "directories",
      title: path ? basename(path) : "文件夹",
      subtitle: null,
      children: [{ type: "categoryCollection", id: "folders", layout: "list", categories: links }]
    });
  }
  if (values.length) {
    components.push({ type: "contentCollection", id, layout: "list", continuation, items: values });
  } else if (!folders.length) {
    components.push(message("此目录没有可读文件。支持 TXT、Markdown、图片、音频和视频。"));
  }
  return document(...components);
}
async function discover(request) {
  if (request.target === "configure") {
    await connection.configure();
    return document(message("请在连接窗口中测试并保存。完成后关闭窗口，点击「打开书库」。"), actions(open, connect));
  }
  const dav = await connection.get();
  if (!dav) return document(message(connection.unreadable ? "无法读取已保存的连接，请重新填写或清除本机连接。" : "连接自己的 WebDAV 目录，阅读文本和图片，播放音频和视频。"), actions(connect));
  if (request.target === "manage") {
    return document(
      message("重新连接可切换目录或账号。也可在连接窗口中断开连接并清除保存的信息。"),
      actions(category("编辑或断开连接", "configure", "globe"), open)
    );
  }
  try {
    return await browse(dav, request);
  } catch (error) {
    if (!(error instanceof DavError)) throw error;
    if (request.cursor) return ctx.errors.raise({ code: "source_access_blocked", message: error.message });
    return document(message(error.message), actions(open, connect));
  }
}
async function search({ query, cursor, pageSize }) {
  if (!query.trim() || !await connection.get()) return { items: [], nextCursor: null, totalCount: 0 };
  return withLibrary(async (dav) => {
    const result = await find(dav, query, cursor, pageSize);
    return {
      items: result.items.map((item) => summary(dav, item)),
      nextCursor: result.nextCursor,
      totalCount: !cursor && !result.nextCursor ? result.items.length : null
    };
  });
}
async function searchSuggestions() {
  return { items: [], nextCursor: null };
}
async function getDetail({ id }) {
  return withLibrary(async (dav) => ({ ...summary(dav, await resolveItem(dav, id)), aliases: [], catalogUrl: null }));
}
async function getChapters({ id, refresh }) {
  return withLibrary(async (dav) => {
    const item = await resolveItem(dav, id);
    const parts = await books.parts(dav, item, refresh);
    const items = parts.map((part, order) => ({
      id: part.id,
      title: part.title,
      order,
      url: null,
      volumeTitle: null,
      wordCount: null,
      updatedAt: item.updatedAt,
      isLocked: false,
      attributes: []
    }));
    const groups = item.kind === "video" || item.kind === "audio" ? [{ id: digest(id + "/" + item.kind), title: item.title, order: 0, episodes: items }] : [];
    return { items, groups };
  });
}
async function getContent({ id, chapterId }) {
  return withLibrary(async (dav) => {
    const item = await resolveItem(dav, id);
    const part = (await books.parts(dav, item)).find((entry) => entry.id === chapterId);
    if (!part) throw new DavError("章节已变更，请刷新目录后重试。");
    return {
      chapterId,
      title: part.title,
      contentKind: item.kind,
      updatedAt: item.updatedAt,
      text: part.text,
      pages: item.pages.map((entry, index) => ({
        id: digest(id + "/" + entry.path),
        index,
        url: resources.image(dav, entry),
        mimeType: imageType(entry.name),
        resourcePolicy: "sessionOnly",
        expiresAt: null,
        width: null,
        height: null
      })),
      media: item.kind === "audio" || item.kind === "video" ? await resources.media(dav, item) : null
    };
  });
}
async function getResource(request) {
  return withLibrary((dav) => resources.readImage(dav, request));
}
export {
  activate,
  discover,
  getChapters,
  getContent,
  getDetail,
  getResource,
  search,
  searchSuggestions
};
