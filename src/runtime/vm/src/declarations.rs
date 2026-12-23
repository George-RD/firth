// The types a program declares (`target-spec.md` §7, `dec.declared-data`).
// `src/interpreter/Firth/Data.lean` states the rules (`Decls.fault?`), and the
// two test the same accepted and refused declarations.

/// One case of a declared type: its name, and the name and type of each field.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CaseDecl {
    pub name: String,
    pub fields: Vec<(String, DataType)>,
}

/// A declared type, by its canonical name. A record is a type with one case.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TypeDecl {
    pub name: String,
    pub cases: Vec<CaseDecl>,
}

/// The declared types of an image, sorted by the bytes of their names. They
/// are well formed: there is no other way to make one than `new`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Declarations(Vec<TypeDecl>);

/// The longest name of a type, a case or a field, in bytes. An answer repeats
/// a type's name with every value of it. A generic type's name spells its
/// arguments, so this is far past any name in source.
pub const MAX_NAME_BYTES: usize = 65_536;

/// The rule that declarations break.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DeclarationFault {
    /// Two types have one name.
    RepeatedType,
    /// The types of an image are not in the order of their names.
    UnsortedTypes,
    /// A type's name is not one a declared type can have, or is not spelled
    /// canonically.
    TypeName,
    NoCase,
    CaseName,
    RepeatedCase,
    FieldName,
    RepeatedField,
    /// The type of a field nests past what a key can name.
    DeepType,
    /// The name of a type, a case or a field is longer than `MAX_NAME_BYTES`.
    LongName,
    /// The type of a field names a type that is not declared.
    UndeclaredType,
}

impl Declarations {
    /// Sorts and checks `types`. Every field's type must be declared in them
    /// too; a type may name itself, or have no finite value.
    pub fn new(mut types: Vec<TypeDecl>) -> Result<Self, DeclarationFault> {
        types.sort_by(|left, right| left.name.as_bytes().cmp(right.name.as_bytes()));
        let declared = Self(types);
        declared.check().map(|()| declared)
    }

    /// The same for types that must be in order already, as in an image.
    fn in_order(types: Vec<TypeDecl>) -> Result<Self, DeclarationFault> {
        if types
            .windows(2)
            .any(|pair| pair[0].name.as_bytes() > pair[1].name.as_bytes())
        {
            return Err(DeclarationFault::UnsortedTypes);
        }
        Self::new(types)
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn iter(&self) -> core::slice::Iter<'_, TypeDecl> {
        self.0.iter()
    }

    /// The cases of a type, or `None` for one that is not declared.
    pub fn cases(&self, name: &str) -> Option<&[CaseDecl]> {
        let index = self
            .0
            .binary_search_by(|decl| decl.name.as_bytes().cmp(name.as_bytes()))
            .ok()?;
        Some(&self.0[index].cases)
    }

    /// The fields of a case, if the type is declared and has it.
    pub fn fields(&self, name: &str, case: u32) -> Option<&[(String, DataType)]> {
        let case = usize::try_from(case).ok()?;
        self.cases(name)?
            .get(case)
            .map(|case| case.fields.as_slice())
    }

    /// Whether every type that `data_type` names is declared.
    fn covers(&self, data_type: &DataType) -> bool {
        match innermost(data_type) {
            DataType::Named(name) => self.cases(name).is_some(),
            _ => true,
        }
    }

    fn check(&self) -> Result<(), DeclarationFault> {
        use DeclarationFault as Fault;
        let require = |holds: bool, fault| if holds { Ok(()) } else { Err(fault) };
        for pair in self.0.windows(2) {
            require(pair[0].name != pair[1].name, Fault::RepeatedType)?;
        }
        let short = |name: &String| require(name.len() <= MAX_NAME_BYTES, Fault::LongName);
        for decl in &self.0 {
            short(&decl.name)?;
            require(KeyReader::is_type_name(&decl.name), Fault::TypeName)?;
            require(!decl.cases.is_empty(), Fault::NoCase)?;
            require(
                distinct(decl.cases.iter().map(|case| &case.name)),
                Fault::RepeatedCase,
            )?;
            for case in &decl.cases {
                short(&case.name)?;
                require(is_member_name(&case.name), Fault::CaseName)?;
                require(
                    distinct(case.fields.iter().map(|(name, _)| name)),
                    Fault::RepeatedField,
                )?;
                for (name, data_type) in &case.fields {
                    short(name)?;
                    require(is_member_name(name), Fault::FieldName)?;
                    require(data_type.nesting() <= MAX_TYPE_NESTING, Fault::DeepType)?;
                    require(self.covers(data_type), Fault::UndeclaredType)?;
                }
            }
        }
        Ok(())
    }

    /// Appends the section of an image that states the types: how many, then
    /// each type's name and cases, each case's name and fields, and each
    /// field's name and type. Every count comes before what it counts.
    fn encode(&self, bytes: &mut Vec<u8>) {
        put_unsigned(bytes, self.0.len() as u64);
        for decl in &self.0 {
            put_string(bytes, &decl.name);
            put_unsigned(bytes, decl.cases.len() as u64);
            for case in &decl.cases {
                put_string(bytes, &case.name);
                put_unsigned(bytes, case.fields.len() as u64);
                for (name, data_type) in &case.fields {
                    put_string(bytes, name);
                    put_data_type(bytes, data_type);
                }
            }
        }
    }

    /// Reads that section. The types must be in order already.
    fn decode(reader: &mut Reader<'_>) -> Result<Self, VmError> {
        let types = reader.counted(|reader| {
            Ok(TypeDecl {
                name: reader.string()?,
                cases: reader.counted(|reader| {
                    Ok(CaseDecl {
                        name: reader.string()?,
                        fields: reader
                            .counted(|reader| Ok((reader.string()?, read_data_type(reader)?)))?,
                    })
                })?,
            })
        })?;
        Self::in_order(types).map_err(VmError::from)
    }

    /// Adds the size of that section.
    fn measure(&self, size: &mut usize) -> Result<(), VmError> {
        measure_add(size, unsigned_size(self.0.len() as u64))?;
        for decl in &self.0 {
            measure_bytes(decl.name.len(), size)?;
            measure_add(size, unsigned_size(decl.cases.len() as u64))?;
            for case in &decl.cases {
                measure_bytes(case.name.len(), size)?;
                measure_add(size, unsigned_size(case.fields.len() as u64))?;
                for (name, data_type) in &case.fields {
                    measure_bytes(name.len(), size)?;
                    measure_data_type(data_type, size)?;
                }
            }
        }
        Ok(())
    }
}

/// `Declarations` for reading or checking one value, which can name one type a
/// great many times. A type is searched for by its name once for each place
/// the name is held, and all the values of a sequence or a field share it.
struct KnownTypes<'a> {
    types: &'a Declarations,
    found: alloc::collections::BTreeMap<usize, Option<&'a [CaseDecl]>>,
}

impl<'a> KnownTypes<'a> {
    fn new(types: &'a Declarations) -> Self {
        Self {
            types,
            found: alloc::collections::BTreeMap::new(),
        }
    }

    /// `name` lives as long as this does, so no other takes its place.
    fn cases(&mut self, name: &'a Arc<str>) -> Option<&'a [CaseDecl]> {
        let types = self.types;
        *self
            .found
            .entry(Arc::as_ptr(name).cast::<()>() as usize)
            .or_insert_with(|| types.cases(name))
    }

    fn fields(&mut self, name: &'a Arc<str>, case: u32) -> Option<&'a [(String, DataType)]> {
        let case = self.cases(name)?.get(usize::try_from(case).ok()?)?;
        Some(&case.fields)
    }
}

/// Whether no name is there twice. It sorts, because an image can give one
/// case as many fields as it has bytes for.
fn distinct<'a>(names: impl Iterator<Item = &'a String>) -> bool {
    let mut names: Vec<&String> = names.collect();
    names.sort_unstable();
    names.windows(2).all(|pair| pair[0] != pair[1])
}

/// Whether a case or a field can have this name.
fn is_member_name(name: &str) -> bool {
    let mut reader = KeyReader::new(name);
    reader.name().is_some() && reader.rest.is_empty() && !name.contains('.')
}
